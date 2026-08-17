# frozen_string_literal: true

module PaymentKit
  # Isolated Rails Engine that exposes POST / for webhook delivery.
  #
  # Loaded only when Rails is present (soft coupling).
  class Engine < ::Rails::Engine
    isolate_namespace PaymentKit
  end
end
