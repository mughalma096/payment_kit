# frozen_string_literal: true

require "net/http"
require "json"
require "openssl"
require "securerandom"
require "uri"

module PaymentKit
  # HTTP client for the PaymentKit API.
  #
  # Authenticates with a Bearer secret key, scopes requests to an account base URL,
  # encodes JSON bodies, auto-paginates list endpoints, maps RFC 7807 errors, and
  # retries transient failures with exponential backoff.
  class Client
    MAX_REDIRECTS = 3
    RETRYABLE_STATUSES = [408, 409, 429, 500, 502, 503, 504].freeze
    REDIRECT_STATUSES = [307, 308].freeze
    RAW_BODY_LIMIT = 800

    def initialize(secret_key: nil, account_id: nil, base_url: nil, api_host: nil,
                   open_timeout: nil, read_timeout: nil, max_retries: nil,
                   signing_secret: nil, configuration: nil)
      base = configuration || PaymentKit.configuration
      @config = base.merge(
        secret_key: secret_key,
        account_id: account_id,
        base_url: base_url,
        api_host: api_host,
        open_timeout: open_timeout,
        read_timeout: read_timeout,
        max_retries: max_retries,
        signing_secret: signing_secret
      )

      raise AuthenticationError, "PaymentKit secret_key is not configured" if blank?(@config.secret_key)
      if @config.secret_key.to_s.match?(/\s/)
        raise AuthenticationError, "PaymentKit secret_key cannot contain whitespace"
      end

      @base_url = @config.resolved_base_url
    end

    attr_reader :base_url

    # --- Customers ----------------------------------------------------------
    def create_customer(params) = post("/customers", params)
    def retrieve_customer(id) = get("/customers/#{id}")
    def update_customer(id, params) = put("/customers/#{id}", params)

    # --- Checkout sessions --------------------------------------------------
    def create_checkout_session(params) = post("/checkout-sessions", params)
    def retrieve_checkout_session(id) = get("/checkout-sessions/#{id}")

    # --- Payment methods ----------------------------------------------------
    def retrieve_payment_method(id) = get("/payments/payment_methods/#{id}")
    def update_payment_method(id, params) = put("/payments/payment_methods/#{id}", params)
    def detach_payment_method(id) = delete("/payments/payment_methods/#{id}")

    # --- Subscriptions ------------------------------------------------------
    def create_subscription(params) = post("/subscriptions", params)
    def retrieve_subscription(id) = get("/subscriptions/#{id}")
    def update_subscription(id, params) = patch("/subscriptions/#{id}", params)
    def update_subscription_items(id, params) = patch("/subscriptions/#{id}/items", params)
    def cancel_subscription(id) = post("/subscriptions/#{id}/cancel", {})
    def reschedule_billing(id, params) = post("/subscriptions/#{id}/reschedule-billing", params)
    def renew_subscription(id) = post("/subscriptions/#{id}/renew", {})
    def change_plan(subscription_id, params) = post("/subscriptions/#{subscription_id}/change-plan", params)

    def create_change_request(subscription_id, params = {})
      post("/subscriptions/#{subscription_id}/change-requests", params)
    end

    def active_change_request(subscription_id)
      get("/subscriptions/#{subscription_id}/change-requests/active")
    end

    def add_change_request_changes(subscription_id, request_id, params)
      patch("/subscriptions/#{subscription_id}/change-requests/#{request_id}", params)
    end

    def preview_change_request(subscription_id, request_id)
      post("/subscriptions/#{subscription_id}/change-requests/#{request_id}/preview", {})
    end

    def apply_change_request(subscription_id, request_id)
      post("/subscriptions/#{subscription_id}/change-requests/#{request_id}/apply", {})
    end

    def cancel_change_request(subscription_id, request_id)
      delete("/subscriptions/#{subscription_id}/change-requests/#{request_id}")
    end

    def pause_subscription(id, params = {}) = post("/subscriptions/#{id}/pause", params)
    def resume_subscription(id, params = {}) = post("/subscriptions/#{id}/resume", params)
    def list_subscriptions(params = {}) = list("/subscriptions", params)

    # --- Invoices -----------------------------------------------------------
    def create_invoice(params) = post("/invoices/", params)
    def retrieve_invoice(id, params = {}) = get("/invoices/#{id}", params)
    def retrieve_invoice_pdf(id) = get("/invoices/#{id}/pdf")
    def pay_invoice(id, params = {}) = post("/invoices/#{id}/collect", params)
    def void_invoice(id) = post("/invoices/#{id}/void", {})
    def finalize_invoice(id) = post("/invoices/#{id}/finalize", {})
    def mark_invoice_uncollectible(id) = post("/invoices/#{id}/mark-uncollectible", {})

    def bill_pending_items(params, idempotency_key: nil)
      request(:post, "/invoices/bill-pending-items", body: params, idempotency_key: idempotency_key)
    end

    # --- Invoice items ------------------------------------------------------
    def create_invoice_item(params) = post("/invoice-items/", params)
    def retrieve_invoice_item(id) = get("/invoice-items/#{id}")
    def update_invoice_item(id, params) = patch("/invoice-items/#{id}", params)

    # --- Payment intents ----------------------------------------------------
    def create_payment_intent(params) = post("/payments/intents", params)
    def retrieve_payment_intent(id) = get("/payments/intents/#{id}")

    # --- Credits ------------------------------------------------------------
    def create_balance_transaction(customer_id, params)
      patch("/customers/#{customer_id}/credit-balance", params)
    end

    # --- Catalog ------------------------------------------------------------
    def list_products(params = {}) = list("/products", params)
    def list_prices(params = {}) = list("/prices", params)
    def retrieve_price(id, params = {}) = get("/prices/#{id}", params)
    def create_price(params) = post("/prices", params)

    # --- Webhooks -----------------------------------------------------------
    # Verifies HMAC-SHA256 over the raw payload (`X-Webhook-Signature: sha256=<hex>`).
    def verify_webhook(payload, signature, secret: nil)
      secret ||= @config.signing_secret
      raise AuthenticationError, "PaymentKit signing_secret is not configured" if blank?(secret)
      raise AuthenticationError, "PaymentKit webhook signature is missing" if blank?(signature)

      received = signature.to_s.sub(/\Asha256=/, "")
      expected = OpenSSL::HMAC.hexdigest("SHA256", secret, payload.to_s)
      unless secure_compare(expected, received)
        raise AuthenticationError, "PaymentKit webhook signature verification failed"
      end

      JSON.parse(payload)
    end

    private

    def get(path, params = {}) = request(:get, path, query: params)
    def post(path, params) = request(:post, path, body: params)
    def put(path, params) = request(:put, path, body: params)
    def patch(path, params) = request(:patch, path, body: params)
    def delete(path) = request(:delete, path)

    def list(path, params)
      params = stringify_keys(params || {})
      results = []
      offset = 0
      limit = params["limit"] || 100

      loop do
        query = params.merge("limit" => limit, "offset" => offset)
        page = request(:get, path, query: query)
        data = Array(page["items"])
        results.concat(data)
        break unless page["has_more"] && !data.empty?

        offset += data.size
      end

      results
    end

    def request(method, path, query: nil, body: nil, idempotency_key: nil, attempt: 0)
      uri = URI("#{@base_url}#{path}")
      unless blank?(query)
        flat = flatten_params(stringify_keys(query))
        uri.query = URI.encode_www_form(flat) unless flat.empty?
      end

      idempotency_key ||= SecureRandom.uuid if idempotent_write?(method, body)
      response = send_with_redirects(method, uri, body, idempotency_key)
      status = response.code.to_i
      return parse_body(response.body) if status.between?(200, 299)

      if RETRYABLE_STATUSES.include?(status) && attempt < @config.max_retries
        sleep(retry_delay(attempt))
        return request(
          method, path,
          query: query, body: body, idempotency_key: idempotency_key, attempt: attempt + 1
        )
      end

      raise error_for(status, response.body)
    rescue Timeout::Error, Errno::ECONNREFUSED, Errno::ECONNRESET, SocketError, IOError => e
      raise APIConnectionError, "PaymentKit connection error: #{e.message}"
    end

    def send_with_redirects(method, uri, body, idempotency_key, redirects = 0)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = @config.open_timeout
      http.read_timeout = @config.read_timeout

      req = build_request(method, uri, body, idempotency_key)
      response = transport(http, req)

      if REDIRECT_STATUSES.include?(response.code.to_i) &&
         present?(response["location"]) &&
         redirects < MAX_REDIRECTS
        target = URI.join(uri, response["location"])
        target.query = uri.query if target.query.nil?
        return send_with_redirects(method, target, body, idempotency_key, redirects + 1)
      end

      response
    end

    # Seam for specs: stub this instead of making live HTTP calls.
    def transport(http, request)
      http.request(request)
    end

    def build_request(method, uri, body, idempotency_key)
      klass = {
        get: Net::HTTP::Get,
        post: Net::HTTP::Post,
        put: Net::HTTP::Put,
        patch: Net::HTTP::Patch,
        delete: Net::HTTP::Delete
      }.fetch(method)

      req = klass.new(uri.request_uri)
      req["Authorization"] = "Bearer #{@config.secret_key}"
      req["Accept"] = "application/json"
      req["Idempotency-Key"] = idempotency_key if idempotency_key
      if body
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(stringify_keys(body))
      end
      req
    end

    def idempotent_write?(method, body)
      method == :post && !body.nil?
    end

    def retry_delay(attempt)
      0.5 * (2**attempt)
    end

    def parse_body(raw)
      return {} if blank?(raw)

      JSON.parse(raw)
    rescue JSON::ParserError
      {}
    end

    def error_for(status, raw)
      parsed = parse_error_json(raw)
      detail = parsed["detail"]
      detail = format_validation_detail(detail) if detail.is_a?(Array)
      message = detail
      message = parsed["title"] if blank?(message)
      message = dig_error_message(parsed) if blank?(message)
      message = parsed["message"] if blank?(message)
      message = raw if blank?(message)
      message = "PaymentKit API error (HTTP #{status})" if blank?(message)

      request_id = parsed["request_id"]

      case status
      when 401, 403
        AuthenticationError.new(message, status: status, body: raw, request_id: request_id)
      when 400, 404, 422
        InvalidRequestError.new(
          with_raw_body(message, raw),
          status: status,
          body: raw,
          request_id: request_id
        )
      when 429
        RateLimitError.new(message, status: status, body: raw, request_id: request_id)
      else
        APIError.new(message, status: status, body: raw, request_id: request_id)
      end
    end

    def parse_error_json(raw)
      JSON.parse(raw.to_s)
    rescue JSON::ParserError
      {}
    end

    def dig_error_message(parsed)
      error = parsed["error"]
      return unless error.is_a?(Hash)

      error["message"]
    end

    def with_raw_body(message, raw)
      body = raw.to_s.strip
      return message if body.empty? || message.to_s.include?(body)

      "#{message} — #{truncate(body, RAW_BODY_LIMIT)}"
    end

    def format_validation_detail(detail)
      Array(detail).filter_map do |entry|
        next entry unless entry.is_a?(Hash)

        location = Array(entry["loc"]).join(".")
        parts = [location.empty? ? nil : location, entry["msg"]].compact
        text = parts.join(": ")
        text.empty? ? nil : text
      end.join("; ")
    end

    def flatten_params(params, prefix = nil)
      return [] if blank?(params)

      params.flat_map do |key, value|
        composed = prefix ? "#{prefix}[#{key}]" : key.to_s
        case value
        when Hash
          flatten_params(stringify_keys(value), composed)
        when Array
          value.flat_map do |item|
            if item.is_a?(Hash) || item.is_a?(Array)
              flatten_params(item.is_a?(Hash) ? stringify_keys(item) : item, "#{composed}[]")
            else
              [["#{composed}[]", item]]
            end
          end
        else
          [[composed, value]]
        end
      end
    end

    def stringify_keys(value)
      case value
      when Hash
        value.each_with_object({}) do |(key, nested), memo|
          memo[key.to_s] = stringify_keys(nested)
        end
      when Array
        value.map { |item| stringify_keys(item) }
      else
        value
      end
    end

    def blank?(value)
      value.nil? || (value.respond_to?(:empty?) && value.empty?) ||
        (value.is_a?(String) && value.strip.empty?)
    end

    def present?(value)
      !blank?(value)
    end

    def truncate(string, limit)
      return string if string.length <= limit

      "#{string[0, limit]}..."
    end

    def secure_compare(left, right)
      return false unless left.bytesize == right.bytesize

      OpenSSL.fixed_length_secure_compare(left, right)
    end
  end
end
