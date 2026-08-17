# frozen_string_literal: true

module PaymentKit
  # Settings shared between global configuration and per-client overrides.
  class Configuration
    DEFAULT_API_HOST = "https://app.paymentkit.com/api"
    DEFAULT_OPEN_TIMEOUT = 10
    DEFAULT_READ_TIMEOUT = 30
    DEFAULT_MAX_RETRIES = 2

    attr_accessor :secret_key, :account_id, :api_host, :base_url,
                  :open_timeout, :read_timeout, :max_retries, :signing_secret

    def initialize
      @api_host = DEFAULT_API_HOST
      @open_timeout = DEFAULT_OPEN_TIMEOUT
      @read_timeout = DEFAULT_READ_TIMEOUT
      @max_retries = DEFAULT_MAX_RETRIES
    end

    def initialize_copy(other)
      super
      @secret_key = other.secret_key
      @account_id = other.account_id
      @api_host = other.api_host
      @base_url = other.base_url
      @open_timeout = other.open_timeout
      @read_timeout = other.read_timeout
      @max_retries = other.max_retries
      @signing_secret = other.signing_secret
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

    def resolved_base_url
      return base_url.to_s.chomp("/") if present?(base_url)

      host = (api_host || DEFAULT_API_HOST).to_s.chomp("/")
      raise InvalidRequestError, "PaymentKit account_id is not configured" if blank?(account_id)

      "#{host}/#{account_id}"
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
