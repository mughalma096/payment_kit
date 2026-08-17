# frozen_string_literal: true

require "securerandom"

module PaymentKit
  # Optional hooks around outbound HTTP requests.
  #
  # Deliberately separate from the webhook event bus: instrumenting API calls
  # through +ActiveSupport::Notifications+ under the +payment_kit.+ namespace
  # would deliver them to +PaymentKit.all+ webhook subscribers.
  #
  #   PaymentKit::Instrumentation.subscribe(:request_end) do |event|
  #     StatsD.timing("payment_kit.request", event.duration * 1000,
  #                   tags: ["path:#{event.path}", "status:#{event.status}"])
  #   end
  #
  # Subscriber exceptions are never allowed to break the API call.
  module Instrumentation
    # Emitted before the request leaves the process.
    class RequestBeginEvent
      # HTTP verb as a Symbol, e.g. +:post+.
      attr_reader :method

      # Request path, relative to the account base URL.
      attr_reader :path

      def initialize(method:, path:) # :nodoc:
        @method = method
        @path = path
      end
    end

    # Emitted once a request has finished, including after retries.
    class RequestEvent
      # HTTP verb as a Symbol, e.g. +:post+.
      attr_reader :method

      # Request path, relative to the account base URL.
      attr_reader :path

      # HTTP status of the final attempt, or +nil+ if no response arrived.
      attr_reader :status

      # Wall-clock seconds for the whole call, retries included.
      attr_reader :duration

      # Number of retries performed; +0+ when the first attempt settled it.
      attr_reader :num_retries

      # PaymentKit request id from the response headers, when present.
      attr_reader :request_id

      def initialize(method:, path:, status:, duration:, num_retries:, request_id: nil) # :nodoc:
        @method = method
        @path = path
        @status = status
        @duration = duration
        @num_retries = num_retries
        @request_id = request_id
      end
    end

    # Topics that may be subscribed to.
    TOPICS = %i[request_begin request_end].freeze

    class << self
      # Registered blocks, keyed by topic and then by subscriber name.
      def subscribers
        @subscribers ||= Hash.new { |hash, key| hash[key] = {} }
      end

      # Registers +block+ for +topic+, which must be +:request_begin+ or
      # +:request_end+. Returns the subscriber name, for use with #unsubscribe.
      def subscribe(topic, name = SecureRandom.uuid, &block)
        raise ArgumentError, "unknown topic: #{topic}" unless TOPICS.include?(topic)
        raise ArgumentError, "subscriber block required" if block.nil?

        subscribers[topic][name] = block
        name
      end

      # Removes the subscriber registered under +name+ for +topic+.
      def unsubscribe(topic, name)
        subscribers[topic].delete(name)
      end

      # Whether +topic+ has any subscribers. The client checks this before
      # building event objects, so an unsubscribed topic costs nothing.
      def subscribers?(topic)
        !subscribers[topic].empty?
      end

      # Notifies subscribers. A raising subscriber must never break the API call,
      # so failures are swallowed after being reported to +$stderr+.
      def notify(topic, event)
        subscribers[topic].each_value do |subscriber|
          subscriber.call(event)
        rescue StandardError => e
          warn("[PaymentKit::Instrumentation] #{topic} subscriber raised: #{e.message}")
        end
      end

      # Drops every subscriber. Intended for test suites.
      def reset!
        @subscribers = nil
      end
    end
  end
end
