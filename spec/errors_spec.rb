# frozen_string_literal: true

RSpec.describe PaymentKit::Error do
  it "extracts request_id from an RFC 7807 body" do
    error = described_class.new(
      "boom",
      status: 400,
      body: { detail: "nope", request_id: "req_123" }.to_json
    )

    expect(error.status).to eq(400)
    expect(error.request_id).to eq("req_123")
  end

  it "exposes the typed hierarchy" do
    expect(PaymentKit::AuthenticationError).to be < PaymentKit::Error
    expect(PaymentKit::InvalidRequestError).to be < PaymentKit::Error
    expect(PaymentKit::RateLimitError).to be < PaymentKit::Error
    expect(PaymentKit::APIError).to be < PaymentKit::Error
    expect(PaymentKit::APIConnectionError).to be < PaymentKit::Error
  end
end
