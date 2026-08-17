# frozen_string_literal: true

RSpec.describe PaymentKit::Client do
  subject(:client) { described_class.new(secret_key: "st_test", base_url: "https://api.test/acc") }

  def fake_response(code, body, headers: {})
    response = instance_double(Net::HTTPResponse, code: code.to_s, body: body)
    allow(response).to receive(:[]) { |key| headers[key] || headers[key.to_s.downcase] }
    response
  end

  after { PaymentKit.reset_configuration! }

  describe "initialization" do
    it "raises when secret_key is missing" do
      expect { described_class.new(base_url: "https://api.test/acc") }
        .to raise_error(PaymentKit::AuthenticationError, /secret_key/)
    end

    it "raises when secret_key contains whitespace" do
      expect { described_class.new(secret_key: "st test", base_url: "https://api.test/acc") }
        .to raise_error(PaymentKit::AuthenticationError, /whitespace/)
    end

    it "raises when account_id is missing and base_url is not provided" do
      expect { described_class.new(secret_key: "st_test") }
        .to raise_error(PaymentKit::InvalidRequestError, /account_id/)
    end

    it "uses global configuration" do
      PaymentKit.configure do |config|
        config.secret_key = "st_global"
        config.account_id = "acc_global"
      end

      global_client = described_class.new
      expect(global_client.base_url).to eq("https://app.paymentkit.com/api/acc_global")
    end
  end

  describe "authentication and encoding" do
    it "sets the Bearer auth header and parses JSON" do
      captured = nil
      allow(client).to receive(:transport) do |_http, req|
        captured = req
        fake_response(200, { "id" => "cus_1", "email" => "a@b.com" }.to_json)
      end

      result = client.retrieve_customer("cus_1")

      expect(captured["Authorization"]).to eq("Bearer st_test")
      expect(result).to eq("id" => "cus_1", "email" => "a@b.com")
    end

    it "sends Idempotency-Key and JSON content type on POSTs" do
      captured = nil
      allow(client).to receive(:transport) do |_http, req|
        captured = req
        fake_response(200, { "id" => "pi_1" }.to_json)
      end

      client.create_payment_intent(amount: 100)

      expect(captured["Idempotency-Key"]).not_to be_nil
      expect(captured["Content-Type"]).to eq("application/json")
      expect(JSON.parse(captured.body)).to eq("amount" => 100)
    end
  end

  describe "resource methods" do
    before do
      allow(client).to receive(:transport)
        .and_return(fake_response(200, { "id" => "ok" }.to_json))
    end

    it "posts customers to /customers" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req.method).to eq("POST")
        expect(req.path).to eq("/acc/customers")
        fake_response(200, { "id" => "cus_1" }.to_json)
      end

      expect(client.create_customer(email: "a@b.com")).to eq("id" => "cus_1")
    end

    it "collects invoices via /collect" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req.method).to eq("POST")
        expect(req.path).to eq("/acc/invoices/inv_1/collect")
        fake_response(200, { "invoice_status" => "paid" }.to_json)
      end

      expect(client.pay_invoice("inv_1", payment_method_id: "pm_1"))
        .to eq("invoice_status" => "paid")
    end

    it "passes a stable idempotency key to bill_pending_items" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req["Idempotency-Key"]).to eq("stable-key")
        fake_response(200, { "invoices" => [] }.to_json)
      end

      client.bill_pending_items({ customer_id: "cus_1" }, idempotency_key: "stable-key")
    end
  end

  describe "list pagination" do
    it "auto-paginates over items/offset while has_more is true" do
      captured_paths = []
      allow(client).to receive(:transport) do |_http, req|
        captured_paths << req.path
        if req.path.include?("offset=1")
          fake_response(200, { "items" => [{ "id" => "b" }], "has_more" => false }.to_json)
        else
          fake_response(200, { "items" => [{ "id" => "a" }], "has_more" => true }.to_json)
        end
      end

      expect(client.list_products(limit: 1)).to eq([{ "id" => "a" }, { "id" => "b" }])
      expect(captured_paths.last).to include("offset=1")
    end
  end

  describe "error mapping" do
    it "maps 401 to AuthenticationError using detail" do
      allow(client).to receive(:transport)
        .and_return(fake_response(401, { "detail" => "bad key", "request_id" => "req_1" }.to_json))

      expect { client.retrieve_customer("x") }
        .to raise_error(PaymentKit::AuthenticationError, /bad key/) do |error|
          expect(error.status).to eq(401)
          expect(error.request_id).to eq("req_1")
        end
    end

    it "maps 422 validation arrays to InvalidRequestError" do
      body = {
        "detail" => [
          { "loc" => %w[body currency], "msg" => "invalid enum" },
          { "loc" => %w[body items 0 price_id], "msg" => "field required" }
        ]
      }.to_json
      allow(client).to receive(:transport).and_return(fake_response(422, body))

      expect { client.create_subscription({}) }
        .to raise_error(PaymentKit::InvalidRequestError, /body.currency: invalid enum/)
    end

    it "maps 429 to RateLimitError" do
      allow(client).to receive(:transport)
        .and_return(fake_response(429, { "title" => "Too Many Requests" }.to_json))

      expect { client.retrieve_customer("x") }.to raise_error(PaymentKit::RateLimitError)
    end

    it "maps other errors to APIError" do
      allow(client).to receive(:sleep)
      allow(client).to receive(:transport)
        .and_return(fake_response(500, { "title" => "Server Error" }.to_json))

      expect { client.retrieve_customer("x") }.to raise_error(PaymentKit::APIError, /Server Error/)
    end

    it "maps connection failures to APIConnectionError" do
      allow(client).to receive(:transport).and_raise(Errno::ECONNREFUSED)

      expect { client.retrieve_customer("x") }
        .to raise_error(PaymentKit::APIConnectionError, /connection error/)
    end
  end

  describe "retries" do
    it "retries a transient 500 and then succeeds" do
      allow(client).to receive(:sleep)
      allow(client).to receive(:transport).and_return(
        fake_response(500, "{}"),
        fake_response(200, { "id" => "pi_1" }.to_json)
      )

      expect(client.create_payment_intent(amount: 100)).to eq("id" => "pi_1")
    end
  end

  describe "redirects" do
    it "follows 307 redirects while preserving method and body" do
      first = fake_response(307, "", headers: { "location" => "/customers/" })
      second = fake_response(200, { "id" => "cus_1" }.to_json)
      allow(client).to receive(:transport).and_return(first, second)

      expect(client.create_customer(email: "a@b.com")).to eq("id" => "cus_1")
    end
  end

  describe "#verify_webhook" do
    let(:secret) { "whsec_test" }
    let(:payload) { { "id" => "evt_1", "type" => "invoice.paid" }.to_json }
    let(:digest) { OpenSSL::HMAC.hexdigest("SHA256", secret, payload) }

    it "returns the parsed event when the sha256= signature matches" do
      expect(client.verify_webhook(payload, "sha256=#{digest}", secret: secret))
        .to eq("id" => "evt_1", "type" => "invoice.paid")
    end

    it "accepts a bare hex signature" do
      expect(client.verify_webhook(payload, digest, secret: secret))
        .to eq("id" => "evt_1", "type" => "invoice.paid")
    end

    it "raises on a mismatched signature" do
      expect { client.verify_webhook(payload, "sha256=deadbeef", secret: secret) }
        .to raise_error(PaymentKit::AuthenticationError, /verification failed/)
    end

    it "fails closed on a blank signature" do
      expect { client.verify_webhook(payload, nil, secret: secret) }
        .to raise_error(PaymentKit::AuthenticationError, /signature is missing/)
    end

    it "raises when no signing secret is configured" do
      expect { client.verify_webhook(payload, "sha256=#{digest}") }
        .to raise_error(PaymentKit::AuthenticationError, /signing_secret/)
    end

    it "uses configuration signing_secret when secret kwarg is omitted" do
      configured = described_class.new(
        secret_key: "st_test",
        base_url: "https://api.test/acc",
        signing_secret: secret
      )

      expect(configured.verify_webhook(payload, "sha256=#{digest}"))
        .to eq("id" => "evt_1", "type" => "invoice.paid")
    end
  end
end
