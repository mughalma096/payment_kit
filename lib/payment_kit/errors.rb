# frozen_string_literal: true

require "json"

module PaymentKit
  # Base error for all PaymentKit failures.
  #
  # PaymentKit returns RFC 7807 problem documents. Standard members (+title+,
  # +detail+, +status+, +instance+, +request_id+) plus any extension members are
  # kept in +problem+ so callers can branch on them without re-parsing the body.
  #
  # Transient failures carry a top-level +error_code+ and +retryable: true+
  # (for example +invoice_locked+ on HTTP 409).
  class Error < StandardError
    # HTTP status of the failing response, or +nil+ for client-side failures.
    attr_reader :status

    # Raw response body as received.
    attr_reader :body

    # PaymentKit request id, from the problem document or the +Request-Id+ header.
    attr_reader :request_id

    # Machine-readable code such as +invoice_locked+, when PaymentKit sends one.
    attr_reader :error_code

    # Parsed RFC 7807 problem document as a Hash; empty when the body was not JSON.
    attr_reader :problem

    # Any attribute not passed explicitly is read from the RFC 7807 +body+.
    def initialize(message = nil, status: nil, body: nil, request_id: nil,
                   error_code: nil, retryable: nil)
      @status = status
      @body = body
      @problem = parse_problem(body)
      @request_id = request_id || @problem["request_id"]
      @error_code = error_code || @problem["error_code"]
      @retryable = retryable.nil? ? @problem["retryable"] : retryable
      super(message)
    end

    # Whether PaymentKit marked this failure as safe to retry unchanged.
    def retryable?
      @retryable == true
    end

    # Reads an RFC 7807 extension member, e.g. +error["invoice_id"]+.
    def [](key)
      @problem[key.to_s]
    end

    # Convenience reader for the +invoice_id+ extension member, when present.
    def invoice_id
      self["invoice_id"]
    end

    # Convenience reader for the +subscription_id+ extension member, when present.
    def subscription_id
      self["subscription_id"]
    end

    private

    def parse_problem(raw)
      return {} if raw.nil? || raw.to_s.empty?

      parsed = JSON.parse(raw.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end
  end

  # Raised when credentials are missing/invalid or the API returns 401.
  class AuthenticationError < Error; end

  # Raised on HTTP 403: the credential is valid but is not allowed to touch this
  # resource. Subclasses AuthenticationError so existing rescues still match.
  class PermissionError < AuthenticationError; end

  # Raised when an inbound webhook signature is missing or does not verify.
  # Subclasses AuthenticationError so existing rescues still match.
  class SignatureVerificationError < AuthenticationError; end

  # Raised for client-side invalid parameters or API 400/404/422 responses.
  class InvalidRequestError < Error; end

  # Raised when a request conflicts with the current resource state (HTTP 409).
  class ConflictError < Error; end

  # Raised when a payment attempt is declined (HTTP 402). The invoice or intent
  # is left in a retry-safe state, so this is a decline rather than a bug.
  class CardError < Error; end

  # Raised when the API rate-limits the client (HTTP 429).
  class RateLimitError < Error; end

  # Raised for unexpected API responses and other HTTP error statuses.
  class APIError < Error; end

  # Raised when the HTTP connection fails (timeouts, refused, reset, etc.).
  class APIConnectionError < Error; end
end
