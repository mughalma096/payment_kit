# frozen_string_literal: true

PaymentKit::Engine.routes.draw do
  root to: "webhook#event", via: :post
end
