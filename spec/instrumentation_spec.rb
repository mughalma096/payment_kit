# frozen_string_literal: true

RSpec.describe PaymentKit::Instrumentation do
  subject(:client) { PaymentKit::Client.new(secret_key: "st_test", base_url: "https://api.test/acc") }

  def fake_response(code, body, headers: {})
    response = instance_double(Net::HTTPResponse, code: code.to_s, body: body)
    allow(response).to receive(:[]) { |key| headers[key] || headers[key.to_s.downcase] }
    response
  end

  describe ".subscribe" do
    it "rejects an unknown topic" do
      expect { described_class.subscribe(:nope) { |_e| nil } }
        .to raise_error(ArgumentError, /unknown topic/)
    end

    it "requires a block" do
      expect { described_class.subscribe(:request_end) }
        .to raise_error(ArgumentError, /block required/)
    end

    it "reports whether a topic has subscribers" do
      expect(described_class.subscribers?(:request_end)).to be(false)
      described_class.subscribe(:request_end) { |_e| nil }
      expect(described_class.subscribers?(:request_end)).to be(true)
    end

    it "removes a subscriber by name" do
      name = described_class.subscribe(:request_end) { |_e| nil }
      described_class.unsubscribe(:request_end, name)
      expect(described_class.subscribers?(:request_end)).to be(false)
    end
  end

  describe "request lifecycle" do
    it "emits request_begin and request_end around a successful call" do
      allow(client).to receive(:transport).and_return(fake_response(200, "{}"))
      topics = []
      described_class.subscribe(:request_begin) { |event| topics << [:begin, event.method, event.path] }
      described_class.subscribe(:request_end) { |event| topics << [:end, event.status, event.num_retries] }

      client.retrieve_customer("cus_1")

      expect(topics).to eq([[:begin, :get, "/customers/cus_1"], [:end, 200, 0]])
    end

    it "reports the retry count and total duration once per logical call" do
      allow(client).to receive(:sleep)
      allow(client).to receive(:transport).and_return(
        fake_response(500, "{}"), fake_response(200, "{}")
      )
      events = []
      described_class.subscribe(:request_end) { |event| events << event }

      client.retrieve_customer("cus_1")

      expect(events.length).to eq(1)
      expect(events.first.num_retries).to eq(1)
      expect(events.first.status).to eq(200)
      expect(events.first.duration).to be >= 0
    end

    it "emits request_end even when the call raises" do
      allow(client).to receive(:transport).and_return(fake_response(404, "{}"))
      events = []
      described_class.subscribe(:request_end) { |event| events << event }

      expect { client.retrieve_customer("cus_1") }.to raise_error(PaymentKit::InvalidRequestError)

      expect(events.first.status).to eq(404)
    end

    it "surfaces the request id from the response header" do
      allow(client).to receive(:transport)
        .and_return(fake_response(200, "{}", headers: { "request-id" => "req_hdr" }))
      events = []
      described_class.subscribe(:request_end) { |event| events << event }

      client.retrieve_customer("cus_1")

      expect(events.first.request_id).to eq("req_hdr")
    end

    it "never lets a raising subscriber break the API call" do
      allow(client).to receive(:transport).and_return(fake_response(200, { "id" => "cus_1" }.to_json))
      described_class.subscribe(:request_end) { |_event| raise "boom" }

      result = nil
      expect { result = client.retrieve_customer("cus_1") }.to output(/subscriber raised/).to_stderr
      expect(result).to eq("id" => "cus_1")
    end
  end
end
