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

    it "posts customers to the documented /customers/ collection path" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req.method).to eq("POST")
        expect(req.path).to eq("/acc/customers/")
        fake_response(200, { "id" => "cus_1" }.to_json)
      end

      expect(client.create_customer(email: "a@b.com")).to eq("id" => "cus_1")
    end

    it "accepts a body positionally, as keywords, or alongside an idempotency key" do
      captured = []
      allow(client).to receive(:transport) do |_http, req|
        captured << [JSON.parse(req.body), req["Idempotency-Key"]]
        fake_response(200, { "id" => "cus_1" }.to_json)
      end

      client.create_customer(email: "a@b.com")
      client.create_customer({ email: "b@c.com" }, idempotency_key: "signup-42")
      client.create_customer(email: "c@d.com", idempotency_key: "signup-43")

      expect(captured.map(&:first)).to eq(
        [{ "email" => "a@b.com" }, { "email" => "b@c.com" }, { "email" => "c@d.com" }]
      )
      expect(captured[1][1]).to eq("signup-42")
      expect(captured[2][1]).to eq("signup-43")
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

    it "retries a 409 flagged retryable by PaymentKit" do
      allow(client).to receive(:sleep)
      locked = { "error_code" => "invoice_locked", "retryable" => true, "detail" => "locked" }.to_json
      allow(client).to receive(:transport).and_return(
        fake_response(409, locked),
        fake_response(200, { "id" => "sub_1" }.to_json)
      )

      expect(client.update_subscription_items("sub_1", items: [])).to eq("id" => "sub_1")
    end

    it "does not retry a 409 that PaymentKit did not flag retryable" do
      allow(client).to receive(:sleep)
      conflict = { "title" => "Conflict", "detail" => "active change request exists" }.to_json
      allow(client).to receive(:transport).and_return(fake_response(409, conflict))

      expect(client).to receive(:transport).once.and_return(fake_response(409, conflict))
      expect { client.create_change_request("sub_1") }
        .to raise_error(PaymentKit::ConflictError, /active change request/)
    end

    it "reuses the same idempotency key across internal retries" do
      allow(client).to receive(:sleep)
      keys = []
      allow(client).to receive(:transport) do |_http, req|
        keys << req["Idempotency-Key"]
        keys.size == 1 ? fake_response(500, "{}") : fake_response(200, "{}")
      end

      client.create_payment_intent(amount: 100)

      expect(keys.uniq.length).to eq(1)
      expect(keys.first).not_to be_nil
    end

    it "sends an idempotency key on charge-first PATCH writes" do
      captured = nil
      allow(client).to receive(:transport) do |_http, req|
        captured = req
        fake_response(200, "{}")
      end

      client.update_subscription_items("sub_1", items: [], proration_behavior: "always_invoice")

      expect(captured.method).to eq("PATCH")
      expect(captured["Idempotency-Key"]).not_to be_nil
    end
  end

  describe "problem details" do
    it "exposes error_code, retryable and extension members" do
      body = {
        "title" => "Invoice Locked", "detail" => "retry shortly", "status" => 409,
        "request_id" => "req_9", "error_code" => "invoice_locked",
        "invoice_id" => "in_1", "subscription_id" => "sub_1", "retryable" => true
      }.to_json
      allow(client).to receive(:sleep)
      allow(client).to receive(:transport).and_return(fake_response(409, body))

      expect { client.retrieve_customer("x") }.to raise_error(PaymentKit::ConflictError) do |error|
        expect(error.error_code).to eq("invoice_locked")
        expect(error).to be_retryable
        expect(error.invoice_id).to eq("in_1")
        expect(error.subscription_id).to eq("sub_1")
        expect(error["request_id"]).to eq("req_9")
      end
    end

    it "maps a 402 decline to CardError" do
      allow(client).to receive(:transport)
        .and_return(fake_response(402, { "detail" => "card declined" }.to_json))

      expect { client.pay_invoice("in_1") }
        .to raise_error(PaymentKit::CardError, /card declined/)
    end

    it "does not retry a 402 decline" do
      allow(client).to receive(:sleep)
      expect(client).to receive(:transport).once
                                           .and_return(fake_response(402, { "detail" => "declined" }.to_json))

      expect { client.pay_invoice("in_1") }.to raise_error(PaymentKit::CardError)
    end

    it "raises instead of silently returning {} for an unparseable success body" do
      allow(client).to receive(:transport).and_return(fake_response(200, "<html>oops</html>"))

      expect { client.retrieve_customer("x") }
        .to raise_error(PaymentKit::APIError, /unparseable body/)
    end

    it "exposes nested error constants for backwards compatibility" do
      expect(described_class::AuthenticationError).to eq(PaymentKit::AuthenticationError)
      expect(described_class::ApiError).to eq(PaymentKit::APIError)
      expect(described_class::ConnectionError).to eq(PaymentKit::APIConnectionError)
    end

    it "distinguishes 403 from 401 while staying rescuable as AuthenticationError" do
      allow(client).to receive(:transport)
        .and_return(fake_response(403, { "detail" => "not your account" }.to_json))

      expect { client.retrieve_customer("x") }
        .to raise_error(PaymentKit::PermissionError, /not your account/)
      expect(PaymentKit::PermissionError.ancestors).to include(PaymentKit::AuthenticationError)
    end

    it "falls back to the response header for request_id" do
      allow(client).to receive(:transport)
        .and_return(fake_response(404, "{}", headers: { "request-id" => "req_hdr" }))

      expect { client.retrieve_customer("x") }
        .to raise_error(PaymentKit::InvalidRequestError) { |e| expect(e.request_id).to eq("req_hdr") }
    end
  end

  describe "Retry-After" do
    it "honours a numeric Retry-After header instead of exponential backoff" do
      delays = []
      allow(client).to receive(:sleep) { |seconds| delays << seconds }
      allow(client).to receive(:transport).and_return(
        fake_response(429, "{}", headers: { "retry-after" => "3" }),
        fake_response(200, "{}")
      )

      client.retrieve_customer("cus_1")

      expect(delays).to eq([3.0])
    end

    it "caps an excessive Retry-After" do
      delays = []
      allow(client).to receive(:sleep) { |seconds| delays << seconds }
      allow(client).to receive(:transport).and_return(
        fake_response(429, "{}", headers: { "retry-after" => "99999" }),
        fake_response(200, "{}")
      )

      client.retrieve_customer("cus_1")

      expect(delays).to eq([PaymentKit::Client::MAX_RETRY_DELAY])
    end

    it "ignores a non-numeric Retry-After (HTTP-date) and backs off exponentially" do
      delays = []
      allow(client).to receive(:sleep) { |seconds| delays << seconds }
      allow(client).to receive(:transport).and_return(
        fake_response(429, "{}", headers: { "retry-after" => "Wed, 21 Oct 2026 07:28:00 GMT" }),
        fake_response(200, "{}")
      )

      client.retrieve_customer("cus_1")

      expect(delays).to eq([0.5])
    end
  end

  describe "#raw_request" do
    it "calls an unwrapped endpoint under the account scope" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req.method).to eq("GET")
        expect(req.path).to eq("/acc/payment-links?limit=10")
        expect(req["Authorization"]).to eq("Bearer st_test")
        fake_response(200, { "items" => [] }.to_json)
      end

      expect(client.raw_request(:get, "/payment-links", params: { limit: 10 }))
        .to eq("items" => [])
    end

    it "sends a body and idempotency key on writes" do
      expect(client).to receive(:transport) do |_http, req|
        expect(req.method).to eq("POST")
        expect(req.path).to eq("/acc/webhook-endpoints/we_1/roll-secret")
        expect(req["Idempotency-Key"]).to eq("roll-1")
        expect(JSON.parse(req.body)).to eq("ttl_seconds" => 3600)
        fake_response(200, "{}")
      end

      client.raw_request(:post, "/webhook-endpoints/we_1/roll-secret",
                         params: { ttl_seconds: 3600 }, idempotency_key: "roll-1")
    end

    it "skips the account prefix when account_scoped is false" do
      unscoped = described_class.new(
        secret_key: "st_test", api_host: "https://api.test/api", account_id: "acc"
      )
      expect(unscoped).to receive(:transport) do |_http, req|
        expect(req.path).to eq("/api/billing-portal/token/tok_1/payment-methods")
        fake_response(200, "{}")
      end

      unscoped.raw_request(:get, "/billing-portal/token/tok_1/payment-methods",
                           account_scoped: false)
    end

    it "maps errors exactly like the typed methods" do
      allow(client).to receive(:transport)
        .and_return(fake_response(422, { "detail" => "bad param" }.to_json))

      expect { client.raw_request(:post, "/anything", params: {}) }
        .to raise_error(PaymentKit::InvalidRequestError, /bad param/)
    end
  end

  describe "documented endpoints" do
    def expect_call(method, path)
      expect(client).to receive(:transport) do |_http, req|
        expect([req.method, req.path]).to eq([method, path])
        fake_response(200, "{}")
      end
    end

    it "cancels a subscription with a refund option" do
      expect_call("POST", "/acc/subscriptions/sub_1/cancel")
      client.cancel_subscription("sub_1", refund_option: "prorated")
    end

    it "schedules and unschedules a cancellation" do
      expect_call("POST", "/acc/subscriptions/sub_1/schedule-cancellation")
      client.schedule_cancellation("sub_1", cancel_at: "2026-06-01T00:00:00Z")

      expect_call("DELETE", "/acc/subscriptions/sub_1/scheduled-cancellation")
      client.cancel_scheduled_cancellation("sub_1")
    end

    it "cancels a scheduled pause and a pending plan change" do
      expect_call("DELETE", "/acc/subscriptions/sub_1/scheduled-pause")
      client.cancel_scheduled_pause("sub_1")

      expect_call("DELETE", "/acc/subscriptions/sub_1/pending-change")
      client.cancel_pending_change("sub_1")
    end

    it "reaches the subscription-scoped change request endpoints" do
      expect_call("POST", "/acc/subscriptions/sub_1/change-requests")
      client.create_change_request("sub_1")

      expect_call("GET", "/acc/subscriptions/sub_1/change-requests/active")
      client.active_change_request("sub_1")

      expect_call("GET", "/acc/subscriptions/sub_1/change-requests/cr_1")
      client.retrieve_change_request("sub_1", "cr_1")

      expect_call("POST", "/acc/subscriptions/sub_1/change-requests/apply")
      client.apply_subscription_changes("sub_1", item_changes: [])
    end

    it "creates and lists customer credit notes" do
      expect_call("POST", "/acc/customers/cus_1/credit-notes")
      client.create_credit_note("cus_1", { amount_atom: 2500, currency: "USD" },
                                idempotency_key: "credit-1")
    end

    it "sets an absolute credit balance target" do
      expect_call("PATCH", "/acc/customers/cus_1/credit-balance")
      client.set_credit_balance("cus_1", amount_atom: 5000, currency: "USD")
    end

    it "warns when the deprecated balance transaction alias is used" do
      allow(client).to receive(:transport).and_return(fake_response(200, "{}"))

      expect { client.create_balance_transaction("cus_1", amount_atom: 5000) }
        .to output(/deprecated/).to_stderr
    end

    it "deactivates a payment method via the documented update endpoint" do
      captured = nil
      allow(client).to receive(:transport) do |_http, req|
        captured = req
        fake_response(200, "{}")
      end

      client.deactivate_payment_method("pm_1")

      expect(captured.method).to eq("PUT")
      expect(captured.path).to eq("/acc/payments/payment_methods/pm_1")
      expect(JSON.parse(captured.body)).to eq("is_active" => false)
    end

    it "creates payment intents on the documented collection path" do
      expect_call("POST", "/acc/payments/intents/")
      client.create_payment_intent(amount_atom: 100, currency: "usd")
    end

    it "lists product prices" do
      allow(client).to receive(:transport) do |_http, req|
        expect(req.path).to start_with("/acc/products/prod_1/prices")
        fake_response(200, { "items" => [], "has_more" => false }.to_json)
      end

      expect(client.list_product_prices("prod_1")).to eq([])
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
