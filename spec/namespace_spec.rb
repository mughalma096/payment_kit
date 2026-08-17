# frozen_string_literal: true

RSpec.describe PaymentKit::Namespace do
  subject(:namespace) { described_class.new("payment_kit.") }

  it "prefixes event names" do
    expect(namespace.call("invoice.paid")).to eq("payment_kit.invoice.paid")
  end

  it "builds a regexp for an exact type" do
    expect(namespace.to_regexp("invoice.paid")).to match("payment_kit.invoice.paid")
    expect(namespace.to_regexp("invoice.paid")).not_to match("payment_kit.invoice.failed")
  end

  it "builds a prefix regexp" do
    expect(namespace.to_regexp("invoice.")).to match("payment_kit.invoice.paid")
    expect(namespace.to_regexp("invoice.")).not_to match("payment_kit.customer.created")
  end

  it "matches the whole namespace when name is nil" do
    expect(namespace.to_regexp(nil)).to match("payment_kit.invoice.paid")
    expect(namespace.to_regexp(nil)).not_to match("other.invoice.paid")
  end
end
