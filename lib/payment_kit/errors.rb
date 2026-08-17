# frozen_string_literal: true

require "json"

module PaymentKit
  # Base error for all PaymentKit failures.
  class Error < StandardError
    attr_reader :status, :body, :request_id

    def initialize(message = nil, status: nil, body: nil, request_id: nil)
      @status = status
      @body = body
      @request_id = request_id || extract_request_id(body)
      super(message)
    end

    private

    def extract_request_id(raw)
      return if raw.nil? || raw.to_s.empty?

      parsed = JSON.parse(raw.to_s)
      parsed["request_id"]
    rescue JSON::ParserError
      nil
    end
  end

  # Raised when credentials are missing/invalid or the API returns 401/403.
  class AuthenticationError < Error; end

  # Raised for client-side invalid parameters or API 400/404/422 responses.
  class InvalidRequestError < Error; end

  # Raised when the API rate-limits the client (HTTP 429).
  class RateLimitError < Error; end

  # Raised for unexpected API responses and other HTTP error statuses.
  class APIError < Error; end

  # Raised when the HTTP connection fails (timeouts, refused, reset, etc.).
  class APIConnectionError < Error; end
end
