# frozen_string_literal: true

RSpec.describe PaymentKit::Configuration do
  subject(:config) { described_class.new }

  it "has documented defaults" do
    expect(config.api_host).to eq("https://app.paymentkit.com/api")
    expect(config.open_timeout).to eq(10)
    expect(config.read_timeout).to eq(30)
    expect(config.max_retries).to eq(2)
  end

  describe "#merge" do
    it "returns a duplicate with overrides applied" do
      config.secret_key = "st_old"
      merged = config.merge(secret_key: "st_new", account_id: "acc_1")

      expect(merged.secret_key).to eq("st_new")
      expect(merged.account_id).to eq("acc_1")
      expect(config.secret_key).to eq("st_old")
    end

    it "raises for unknown options" do
      expect { config.merge(unknown: true) }.to raise_error(ArgumentError, /Unknown configuration/)
    end
  end

  describe "#resolved_base_url" do
    it "builds host/account_id when base_url is absent" do
      config.account_id = "acc_prod_1"
      expect(config.resolved_base_url).to eq("https://app.paymentkit.com/api/acc_prod_1")
    end

    it "prefers an explicit base_url" do
      config.base_url = "https://api.test/acc/"
      config.account_id = "ignored"
      expect(config.resolved_base_url).to eq("https://api.test/acc")
    end

    it "raises when account_id is missing" do
      expect { config.resolved_base_url }.to raise_error(PaymentKit::InvalidRequestError, /account_id/)
    end
  end

  describe "signing secrets" do
    it "exposes singular signing_secret as the first secret" do
      config.signing_secrets = %w[whsec_a whsec_b]
      expect(config.signing_secret).to eq("whsec_a")
    end

    it "assigns singular signing_secret as a one-element list" do
      config.signing_secret = "whsec_only"
      expect(config.signing_secrets).to eq(["whsec_only"])
    end
  end
end
