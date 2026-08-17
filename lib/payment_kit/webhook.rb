# frozen_string_literal: true

require "json"
require "openssl"

module PaymentKit
  # Webhook signature verification and event construction (Rails-free PORO).
  #
  # PaymentKit delivers +X-Webhook-Signature: sha256=<hex>+ over the raw body.
  # Multiple signing secrets are tried in order, which is what the +roll-secret+
  # grace period requires: during rotation both the old and new secret are live.
  module Webhook
    module_function

    # Verifies +payload+ against +signature+ using one or more secrets and returns
    # the parsed JSON event as a Hash.
    #
    # +payload+::   raw request body String, never a re-serialised version
    # +signature+:: +X-Webhook-Signature+ header value
    # +secrets+::   one signing secret String, or an Array of them
    #
    # Raises AuthenticationError when no signing secret is configured,
    # SignatureVerificationError when the signature is missing or does not
    # verify, and InvalidRequestError when the verified payload is not JSON.
    def construct_event(payload, signature, secrets)
      secret_list = Array(secrets).flatten.compact.reject { |value| blank?(value) }
      raise AuthenticationError, "PaymentKit signing_secret is not configured" if secret_list.empty?

      raise SignatureVerificationError, "PaymentKit webhook signature is missing" if blank?(signature)

      verified = secret_list.any? { |secret| signature_valid?(payload, signature, secret) }
      raise SignatureVerificationError, "PaymentKit webhook signature verification failed" unless verified

      parse_payload(payload)
    end

    def signature_valid?(payload, signature, secret) # :nodoc:
      received = signature.to_s.sub(/\Asha256=/, "")
      expected = OpenSSL::HMAC.hexdigest("SHA256", secret, payload.to_s)
      secure_compare(expected, received)
    end

    # Parsing happens only after a secret verified the payload, so a malformed
    # body is reported as a bad request rather than a signature failure.
    def parse_payload(payload)
      JSON.parse(payload.to_s)
    rescue JSON::ParserError => e
      raise InvalidRequestError, "PaymentKit webhook payload is not valid JSON: #{e.message}"
    end

    def blank?(value) # :nodoc:
      value.nil? || (value.respond_to?(:empty?) && value.empty?) ||
        (value.is_a?(String) && value.strip.empty?)
    end

    def secure_compare(left, right) # :nodoc:
      return false unless left.bytesize == right.bytesize

      OpenSSL.fixed_length_secure_compare(left, right)
    end

    private_class_method :signature_valid?, :parse_payload, :blank?, :secure_compare
  end
end
