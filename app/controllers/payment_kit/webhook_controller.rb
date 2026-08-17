# frozen_string_literal: true

module PaymentKit
  # HTTP entrypoint: verify signature(s) → dedupe → instrument → 200 OK.
  #
  # PaymentKit treats 4xx as a permanent failure (no retry) and retries 5xx or
  # timeouts five times over roughly 27 hours, so failure mapping matters:
  #
  # * bad/missing signature      → 401, never retried
  # * verified but unparseable   → 400, never retried
  # * subscriber raised          → 500 by default (retried), or 200 when
  #                                +PaymentKit.error_handler+ is configured
  #
  # Endpoints must answer within 30 seconds, so subscribers should enqueue work
  # rather than perform it inline.
  class WebhookController < ActionController::Base
    if respond_to?(:skip_forgery_protection)
      skip_forgery_protection
    elsif respond_to?(:protect_from_forgery)
      skip_before_action :verify_authenticity_token, raise: false
    end

    # Handles one webhook delivery: verify, deduplicate, dispatch, answer.
    def event
      # raw_post (not body.read) so verification still sees the exact bytes
      # after middleware or param parsing has consumed the request stream.
      PaymentKit.process_webhook(
        request.raw_post,
        request.headers["X-Webhook-Signature"]
      )
      head :ok
    rescue AuthenticationError => e
      logger&.error("[PaymentKit::WebhookController] #{e.message}")
      head :unauthorized
    rescue InvalidRequestError => e
      logger&.error("[PaymentKit::WebhookController] #{e.message}")
      head :bad_request
    rescue StandardError => e
      raise if PaymentKit.error_handler.nil?

      PaymentKit.error_handler.call(e, request)
      head :ok
    end
  end
end
