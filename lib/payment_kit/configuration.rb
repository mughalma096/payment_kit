# frozen_string_literal: true

module PaymentKit
  # Settings shared between global configuration and per-client overrides.
  class Configuration
    # API host root, without the account segment.
    DEFAULT_API_HOST = "https://app.paymentkit.com/api"
    # TCP connect timeout, in seconds.
    DEFAULT_OPEN_TIMEOUT = 10
    # Response read timeout, in seconds.
    DEFAULT_READ_TIMEOUT = 30
    # Attempts made after a transient failure before giving up.
    DEFAULT_MAX_RETRIES = 2

    # Server secret token (+st_prod_...+). Never expose this in a browser.
    attr_accessor :secret_key

    # Account external id (+acc_prod_...+), used as the API path prefix.
    attr_accessor :account_id

    # API host root; defaults to DEFAULT_API_HOST.
    attr_accessor :api_host

    # Full base URL override. When set, +account_id+ is not appended.
    attr_accessor :base_url

    # TCP connect timeout, in seconds.
    attr_accessor :open_timeout

    # Response read timeout, in seconds.
    attr_accessor :read_timeout

    # Attempts made after a transient failure before giving up.
    attr_accessor :max_retries

    # Webhook signing secrets (+whsec_...+), tried in order during rotation.
    attr_accessor :signing_secrets

    # Builds a configuration with the DEFAULT_* values and no credentials.
    def initialize
      @api_host = DEFAULT_API_HOST
      @open_timeout = DEFAULT_OPEN_TIMEOUT
      @read_timeout = DEFAULT_READ_TIMEOUT
      @max_retries = DEFAULT_MAX_RETRIES
      @signing_secrets = nil
    end

    def initialize_copy(other) # :nodoc:
      super
      @secret_key = other.secret_key
      @account_id = other.account_id
      @api_host = other.api_host
      @base_url = other.base_url
      @open_timeout = other.open_timeout
      @read_timeout = other.read_timeout
      @max_retries = other.max_retries
      @signing_secrets = other.signing_secrets&.dup
    end

    # Singular accessor for the first signing secret.
    def signing_secret
      Array(signing_secrets).compact.first
    end

    # Assigns a single signing secret, replacing any already configured.
    def signing_secret=(value)
      @signing_secrets = value.nil? ? nil : Array(value)
    end

    # Merge keyword overrides into a duplicate configuration.
    def merge(**overrides)
      dup.tap do |config|
        overrides.each do |key, value|
          next if value.nil?

          writer = "#{key}="
          raise ArgumentError, "Unknown configuration option: #{key}" unless config.respond_to?(writer)

          config.public_send(writer, value)
        end
      end
    end

    # Base URL every account-scoped request is sent to: an explicit +base_url+
    # when set, otherwise <tt>{api_host}/{account_id}</tt>.
    #
    # Raises InvalidRequestError when neither is configured.
    def resolved_base_url
      return base_url.to_s.chomp("/") if present?(base_url)

      host = (api_host || DEFAULT_API_HOST).to_s.chomp("/")
      raise InvalidRequestError, "PaymentKit account_id is not configured" if blank?(account_id)

      "#{host}/#{account_id}"
    end

    # Base for endpoints that are not account-scoped (e.g. the customer portal
    # surface). An explicit +base_url+ wins, since the account segment cannot be
    # reliably stripped back off it.
    def unscoped_base_url
      return base_url.to_s.chomp("/") if present?(base_url)

      (api_host || DEFAULT_API_HOST).to_s.chomp("/")
    end

    private

    def blank?(value)
      value.nil? || (value.respond_to?(:empty?) && value.empty?) ||
        (value.is_a?(String) && value.strip.empty?)
    end

    def present?(value)
      !blank?(value)
    end
  end
end
