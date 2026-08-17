# frozen_string_literal: true

module PaymentKit
  module Resources
    # Payment intents, payment methods, refunds and checkout sessions.
    module Payments
      # --- Payment intents ----------------------------------------------------

      # POST /payments/intents/ — takes +customer_id+, +amount_atom+,
      # +currency+, +payment_method_id+, +processor_id+ and +metadata+.
      def create_payment_intent(params = nil, **)
        post("/payments/intents/", params, **)
      end

      # Supports <tt>expand: "checkout_attempt"</tt>.
      def retrieve_payment_intent(id, params = {}) = get("/payments/intents/#{id}", params)

      # GET /payments/intents/ — auto-paginated Array of payment intents.
      def list_payment_intents(params = {}) = list("/payments/intents/", params)

      # Auto-paginated Array of refunds recorded against a payment intent.
      def list_refunds_by_intent(payment_intent_id, params = {})
        list("/payments/refunds/by_intent/#{payment_intent_id}", params)
      end

      # Auto-paginated Array of processor attempts for a payment intent.
      def list_attempts_by_intent(payment_intent_id, params = {})
        list("/payments/processor_attempts/by_intent/#{payment_intent_id}", params)
      end

      # --- Payment methods ----------------------------------------------------

      # POST /payments/payment_methods/
      def create_payment_method(params = nil, **)
        post("/payments/payment_methods/", params, **)
      end

      # GET /payments/payment_methods/{id}
      def retrieve_payment_method(id) = get("/payments/payment_methods/#{id}")

      # PUT /payments/payment_methods/{id}
      def update_payment_method(id, params = nil, **)
        put("/payments/payment_methods/#{id}", params, **)
      end

      # Documented way to take a card out of use: flips +is_active+ to false.
      # Prefer this over #detach_payment_method.
      def deactivate_payment_method(id) = update_payment_method(id, is_active: false)

      # Removes the payment method outright.
      #
      # NOTE: PaymentKit documents deletion only on the customer-portal surface
      # (<tt>DELETE /billing-portal/token/{token}/payment-methods/{id}</tt>). This
      # account-scoped delete is kept for backwards compatibility; if your account
      # returns 404/405, use #deactivate_payment_method instead.
      def detach_payment_method(id) = delete("/payments/payment_methods/#{id}")

      # --- Checkout sessions --------------------------------------------------

      # Returns a session carrying the +secure_token+ used to initialise
      # PaymentKit.js or redirect to hosted checkout. +line_items+,
      # +success_url+ and +return_url+ are required.
      def create_checkout_session(params = nil, **)
        post("/checkout-sessions", params, **)
      end

      # GET /checkout-sessions/{id}
      def retrieve_checkout_session(id) = get("/checkout-sessions/#{id}")
    end
  end
end
