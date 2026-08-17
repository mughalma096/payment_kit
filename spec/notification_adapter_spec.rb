# frozen_string_literal: true

RSpec.describe PaymentKit::NotificationAdapter do
  it "invokes the subscriber with the notification payload" do
    received = nil
    adapter = described_class.call(->(event) { received = event })

    adapter.call("payment_kit.invoice.paid", Time.now, Time.now, "id", { "type" => "invoice.paid" })

    expect(received).to eq("type" => "invoice.paid")
  end
end
