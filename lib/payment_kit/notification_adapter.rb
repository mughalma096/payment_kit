# frozen_string_literal: true

module PaymentKit
  # Adapts ActiveSupport::Notifications' multi-argument callback to +#call(event)+.
  class NotificationAdapter
    # Wraps +subscriber+ so the notification backend can invoke it.
    def self.call(subscriber)
      new(subscriber)
    end

    def initialize(subscriber) # :nodoc:
      @subscriber = subscriber
    end

    # Receives the backend's callback arguments and forwards only the payload.
    def call(*args)
      event = args.last
      @subscriber.call(event)
    end
  end
end
