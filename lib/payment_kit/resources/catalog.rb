# frozen_string_literal: true

module PaymentKit
  module Resources
    # Products and prices.
    module Catalog
      # GET /products/ — auto-paginated Array of products.
      def list_products(params = {}) = list("/products/", params)

      # GET /products/{id}
      def retrieve_product(id) = get("/products/#{id}")

      # POST /products/ — takes +name+, +description+, +is_active+,
      # +default_price_id+, +metadata+, +custom_fields+.
      def create_product(params = nil, **) = post("/products/", params, **)

      # PATCH /products/{id} — only the fields you send are changed.
      def update_product(id, params = nil, **) = patch("/products/#{id}", params, **)

      # GET /products/{id}/prices — auto-paginated Array of the product's prices.
      def list_product_prices(product_id, params = {})
        list("/products/#{product_id}/prices", params)
      end

      # GET /prices/ — auto-paginated Array of prices.
      def list_prices(params = {}) = list("/prices/", params)

      # GET /prices/{id}
      def retrieve_price(id, params = {}) = get("/prices/#{id}", params)

      # POST /prices/ — takes +product_id+, +currency+, +unit_amount_atom+,
      # +pricing_type+, +billing_scheme+, +recurring_interval+ and friends.
      def create_price(params = nil, **) = post("/prices/", params, **)
    end
  end
end
