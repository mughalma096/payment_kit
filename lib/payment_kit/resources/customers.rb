# frozen_string_literal: true

module PaymentKit
  # Endpoint methods, grouped by resource and mixed into PaymentKit::Client.
  #
  # Each module assumes the private request helpers the client provides, so the
  # modules are not useful on their own.
  module Resources
    # Customers, credit balance and credit notes.
    #
    # Write methods accept the body positionally or as keywords, and take an
    # optional +idempotency_key:+:
    #
    #   client.create_customer(email: "a@b.com")
    #   client.create_customer({ email: "a@b.com" }, idempotency_key: "signup-42")
    module Customers
      # POST /customers/ — takes +email+, +first_name+, +last_name+,
      # +business_name+, +address+, +currency+, +metadata+ and friends.
      def create_customer(params = nil, **) = post("/customers/", params, **)

      # GET /customers/{id}
      def retrieve_customer(id) = get("/customers/#{id}")

      # PUT /customers/{id} — only the fields you send are changed.
      def update_customer(id, params = nil, **) = put("/customers/#{id}", params, **)

      # GET /customers/ — auto-paginated Array of customers.
      def list_customers(params = {}) = list("/customers/", params)

      # Sets the customer's credit balance to an ABSOLUTE target for the given
      # currency — PaymentKit issues or voids credit to reach it. This is not a
      # delta; use #create_credit_note to add credit incrementally.
      #
      #   client.set_credit_balance("cus_1", amount_atom: 5000, currency: "USD")
      def set_credit_balance(customer_id, params = nil, **)
        patch("/customers/#{customer_id}/credit-balance", params, **)
      end

      # *Deprecated.* Use #set_credit_balance. The name implied delta semantics,
      # but the endpoint sets an absolute target balance.
      def create_balance_transaction(customer_id, params = nil, **)
        warn("[PaymentKit] create_balance_transaction is deprecated; use set_credit_balance. " \
             "The endpoint sets an absolute target balance, not a delta.")
        set_credit_balance(customer_id, params, **)
      end

      # Appends a credit note (an additive adjustment) to the customer balance.
      # Always pass a stable +idempotency_key+: a double submit issues two notes.
      #
      # +reason+ is required and must be one of +proration_excess+,
      # +manual_adjustment+, +auto_apply+ or +debit_settlement+.
      def create_credit_note(customer_id, params = nil, **)
        post("/customers/#{customer_id}/credit-notes", params, **)
      end

      # GET /customers/{id}/credit-notes — newest first; filter with +currency+.
      def list_credit_notes(customer_id, params = {})
        list("/customers/#{customer_id}/credit-notes", params)
      end
    end
  end
end
