# frozen_string_literal: true

RSpec.describe "PaymentKit event bus" do
  describe ".subscribe / .instrument" do
    it "delivers matching events to a block subscriber" do
      received = nil
      PaymentKit.subscribe("invoice.paid") { |event| received = event }

      PaymentKit.instrument("id" => "evt_1", "type" => "invoice.paid")

      expect(received).to eq("id" => "evt_1", "type" => "invoice.paid")
    end

    it "delivers matching events to a callable subscriber" do
      subscriber = Class.new do
        attr_reader :event

        def call(event)
          @event = event
        end
      end.new

      PaymentKit.subscribe("invoice.paid", subscriber)
      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_2")

      expect(subscriber.event["id"]).to eq("evt_2")
    end

    it "supports prefix subscriptions" do
      types = []
      PaymentKit.subscribe("invoice.") { |event| types << event["type"] }

      PaymentKit.instrument("type" => "invoice.paid")
      PaymentKit.instrument("type" => "invoice.failed")
      PaymentKit.instrument("type" => "customer.created")

      expect(types).to eq(%w[invoice.paid invoice.failed])
    end

    it "does not notify when event_filter returns nil" do
      called = false
      PaymentKit.event_filter = ->(_event) {}
      PaymentKit.subscribe("invoice.paid") { called = true }

      result = PaymentKit.instrument("type" => "invoice.paid")

      expect(result).to be_nil
      expect(called).to be(false)
    end

    it "allows event_filter to transform the event" do
      received = nil
      PaymentKit.event_filter = ->(event) { event.merge("filtered" => true) }
      PaymentKit.subscribe("invoice.paid") { |event| received = event }

      PaymentKit.instrument("type" => "invoice.paid")

      expect(received["filtered"]).to be(true)
    end
  end

  describe ".all" do
    it "receives every namespaced event" do
      types = []
      PaymentKit.all { |event| types << event["type"] }

      PaymentKit.instrument("type" => "invoice.paid")
      PaymentKit.instrument("type" => "customer.created")

      expect(types).to eq(%w[invoice.paid customer.created])
    end
  end

  describe ".listening?" do
    it "reports when an exact type has a subscriber" do
      expect(PaymentKit.listening?("invoice.paid")).to be(false)
      PaymentKit.subscribe("invoice.paid") { |_event| nil }
      expect(PaymentKit.listening?("invoice.paid")).to be(true)
    end
  end

  describe ".process_webhook" do
    let(:secret) { "whsec_process" }
    let(:payload) { { "id" => "evt_9", "type" => "invoice.paid" }.to_json }
    let(:signature) { "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", secret, payload)}" }

    it "verifies, instruments, and returns the event" do
      PaymentKit.signing_secret = secret
      received = nil
      PaymentKit.subscribe("invoice.paid") { |event| received = event }

      event = PaymentKit.process_webhook(payload, signature)

      expect(event["id"]).to eq("evt_9")
      expect(received["id"]).to eq("evt_9")
    end

    it "raises AuthenticationError for a bad signature" do
      PaymentKit.signing_secret = secret
      expect { PaymentKit.process_webhook(payload, "sha256=deadbeef") }
        .to raise_error(PaymentKit::AuthenticationError)
    end

    it "drops the delivery when event_retriever returns nil" do
      PaymentKit.signing_secret = secret
      received = []
      PaymentKit.subscribe("invoice.paid") { |event| received << event }
      seen = []
      PaymentKit.event_retriever = lambda { |event|
        next nil if seen.include?(event["id"])

        seen << event["id"]
        event
      }

      first = PaymentKit.process_webhook(payload, signature)
      second = PaymentKit.process_webhook(payload, signature)

      expect(first["id"]).to eq("evt_9")
      expect(second).to be_nil
      expect(received.length).to eq(1)
    end

    it "passes the verified event to event_retriever before dispatch" do
      PaymentKit.signing_secret = secret
      seen = nil
      PaymentKit.event_retriever = ->(event) { seen = event }

      PaymentKit.process_webhook(payload, signature)

      expect(seen["type"]).to eq("invoice.paid")
    end
  end

  describe "subscriber failure isolation" do
    it "fails the instrument call by default when a subscriber raises" do
      reached = []
      PaymentKit.subscribe("invoice.paid") { raise "boom" }
      PaymentKit.subscribe("invoice.paid") { reached << :second }

      # ActiveSupport still runs the remaining subscribers, then re-raises, so the
      # webhook request fails and PaymentKit redelivers the whole event.
      expect { PaymentKit.instrument("type" => "invoice.paid") }.to raise_error("boom")
      expect(reached).to eq([:second])
    end

    it "aggregates into InstrumentationSubscriberError when several subscribers raise" do
      PaymentKit.subscribe("invoice.paid") { raise "one" }
      PaymentKit.subscribe("invoice.paid") { raise "two" }

      expect { PaymentKit.instrument("type" => "invoice.paid") }
        .to raise_error(ActiveSupport::Notifications::InstrumentationSubscriberError)
    end

    it "reports and continues when subscriber_error_handler is set" do
      reported = []
      reached = []
      PaymentKit.subscriber_error_handler = ->(error, event) { reported << [error.message, event["id"]] }
      PaymentKit.subscribe("invoice.paid") { raise "boom" }
      PaymentKit.subscribe("invoice.paid") { reached << :second }

      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_1")

      expect(reported).to eq([%w[boom evt_1]])
      expect(reached).to eq([:second])
    end

    it "reads the handler at dispatch time, so it can be set after subscribing" do
      reported = []
      PaymentKit.subscribe("invoice.paid") { raise "late" }
      PaymentKit.subscriber_error_handler = ->(error, _event) { reported << error.message }

      PaymentKit.instrument("type" => "invoice.paid")

      expect(reported).to eq(["late"])
    end
  end

  describe ".configure" do
    it "yields configuration when the block takes an argument" do
      PaymentKit.configure { |config| config.secret_key = "st_dsl" }

      expect(PaymentKit.configuration.secret_key).to eq("st_dsl")
    end

    it "evaluates against the module when the block takes no argument" do
      received = []
      PaymentKit.configure do
        subscribe("invoice.paid") { |event| received << event["id"] }
      end

      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_dsl")

      expect(received).to eq(["evt_dsl"])
    end

    it "requires a block" do
      expect { PaymentKit.configure }.to raise_error(ArgumentError, /requires a block/)
    end
  end

  describe "pluggable plumbing" do
    it "uses a replacement namespace for both subscribe and instrument" do
      PaymentKit.namespace = PaymentKit::Namespace.new("custom_prefix.")
      received = []
      PaymentKit.subscribe("invoice.paid") { |event| received << event["id"] }

      names = []
      ActiveSupport::Notifications.subscribe(/\Acustom_prefix\./) { |name, *_| names << name }
      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_ns")

      expect(received).to eq(["evt_ns"])
      expect(names).to eq(["custom_prefix.invoice.paid"])
    end

    it "routes instrument and subscribe through a replacement backend" do
      backend = Class.new do
        attr_reader :instrumented, :subscribed

        def initialize
          @instrumented = []
          @subscribed = []
        end

        def instrument(name, payload) = @instrumented << [name, payload]
        def subscribe(pattern, callable) = @subscribed << [pattern, callable]
      end.new

      PaymentKit.backend = backend
      PaymentKit.subscribe("invoice.paid") { |_event| nil }
      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_b")

      expect(backend.instrumented).to eq([["payment_kit.invoice.paid", { "type" => "invoice.paid", "id" => "evt_b" }]])
      expect(backend.subscribed.length).to eq(1)
      expect(backend.subscribed.first.first).to eq(/\Apayment_kit\.invoice\.paid/)
    end

    it "wraps subscribers with a replacement adapter" do
      adapter = Class.new do
        def self.calls = @calls ||= []

        def self.call(subscriber)
          calls << subscriber
          ->(*args) { subscriber.call(args.last) }
        end
      end

      PaymentKit.adapter = adapter
      received = []
      PaymentKit.subscribe("invoice.paid") { |event| received << event["id"] }

      PaymentKit.instrument("type" => "invoice.paid", "id" => "evt_a")

      expect(adapter.calls.length).to eq(1)
      expect(received).to eq(["evt_a"])
    end

    it "reports false from listening? when the backend notifier cannot answer" do
      PaymentKit.backend = Class.new do
        def notifier = Object.new
      end.new

      expect(PaymentKit.listening?("invoice.paid")).to be(false)
    end
  end

  describe "malformed events" do
    it "raises rather than dispatching an event with no type" do
      expect { PaymentKit.instrument("id" => "evt_1") }
        .to raise_error(PaymentKit::InvalidRequestError, /missing a type/)
    end

    it "does not leak a typeless event to .all subscribers" do
      received = []
      PaymentKit.all { |event| received << event }

      expect { PaymentKit.instrument("id" => "evt_1") }
        .to raise_error(PaymentKit::InvalidRequestError)
      expect(received).to be_empty
    end
  end

  describe "signing secret accessors" do
    it "stores singular and plural secrets on configuration" do
      PaymentKit.signing_secret = "whsec_one"
      expect(PaymentKit.signing_secrets).to eq(["whsec_one"])

      PaymentKit.signing_secrets = %w[whsec_a whsec_b]
      expect(PaymentKit.signing_secret).to eq("whsec_a")
      expect(PaymentKit.configuration.signing_secrets).to eq(%w[whsec_a whsec_b])
    end
  end
end
