# frozen_string_literal: true

RSpec.describe PaymentKit do
  after { PaymentKit.reset_configuration! }

  it "has a version number" do
    expect(PaymentKit::VERSION).not_to be_nil
  end

  describe ".configure" do
    it "yields and stores configuration" do
      PaymentKit.configure do |config|
        config.secret_key = "st_prod_test"
        config.account_id = "acc_prod_test"
      end

      expect(PaymentKit.configuration.secret_key).to eq("st_prod_test")
      expect(PaymentKit.configuration.account_id).to eq("acc_prod_test")
    end
  end
end
