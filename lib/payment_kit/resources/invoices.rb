# frozen_string_literal: true

module PaymentKit
  module Resources
    # Invoices and floating (pending) invoice items.
    module Invoices
      # POST /invoices/ — creates a one-off invoice in +draft+. Each entry in
      # +items+ takes an +amount+, a +unit_amount+ with +quantity+, or a
      # catalog +price_id+.
      def create_invoice(params = nil, **) = post("/invoices/", params, **)

      # Supports +expand+, e.g. <tt>retrieve_invoice("in_1", expand: "custom_fields")</tt>.
      def retrieve_invoice(id, params = {}) = get("/invoices/#{id}", params)

      # GET /invoices/ — auto-paginated Array of invoices.
      def list_invoices(params = {}) = list("/invoices/", params)

      # Returns <tt>{ "pdf_url" => ..., "status" => "available" | "generating" }</tt>;
      # poll again while +status+ is +generating+.
      def retrieve_invoice_pdf(id) = get("/invoices/#{id}/pdf")

      # Attempts collection on an open invoice (finalizing it first if draft).
      # A decline raises PaymentKit::CardError and leaves the invoice payable.
      def pay_invoice(id, params = nil, **) = post("/invoices/#{id}/collect", params, **)

      # Cancels the invoice so no payment is expected.
      def void_invoice(id, **) = post("/invoices/#{id}/void", {}, **)

      # Moves a draft invoice to +open+ and locks its amounts.
      def finalize_invoice(id, **) = post("/invoices/#{id}/finalize", {}, **)

      # Only permitted from +OPEN+ or +PAST_DUE+; other states return 422.
      def mark_invoice_uncollectible(id, **)
        post("/invoices/#{id}/mark-uncollectible", {}, **)
      end

      # Sweeps floating items into standalone invoices (one per currency),
      # finalizes them and attempts collection. Always pass a stable
      # +idempotency_key+ or duplicate requests create duplicate invoices.
      def bill_pending_items(params = nil, **)
        post("/invoices/bill-pending-items", params, **)
      end

      # --- Invoice items ------------------------------------------------------

      # POST /invoice-items/ — creates a floating (pending) item, collected at
      # the next renewal or on demand via #bill_pending_items. The subscription
      # must be +active+ or +trialing+ and belong to the same customer.
      def create_invoice_item(params = nil, **) = post("/invoice-items/", params, **)

      # GET /invoice-items/{id}
      def retrieve_invoice_item(id) = get("/invoice-items/#{id}")

      # GET /invoice-items/ — auto-paginated; filter with +subscription_id+ and
      # <tt>status: "floating"</tt> to list pending items.
      def list_invoice_items(params = {}) = list("/invoice-items/", params)

      # PATCH /invoice-items/{id}
      def update_invoice_item(id, params = nil, **)
        patch("/invoice-items/#{id}", params, **)
      end
    end
  end
end
