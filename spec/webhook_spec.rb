# frozen_string_literal: true

RSpec.describe PaymentKit::Webhook do
  let(:secret) { "whsec_test" }
  let(:payload) { { "id" => "evt_1", "type" => "invoice.paid" }.to_json }
  let(:digest) { OpenSSL::HMAC.hexdigest("SHA256", secret, payload) }

  describe ".construct_event" do
    it "returns the parsed event when the signature matches" do
      expect(described_class.construct_event(payload, "sha256=#{digest}", secret))
        .to eq("id" => "evt_1", "type" => "invoice.paid")
    end

    it "tries signing secrets in order" do
      event = described_class.construct_event(payload, "sha256=#{digest}", %w[whsec_wrong whsec_test])
      expect(event["id"]).to eq("evt_1")
    end

    it "raises SignatureVerificationError when every secret fails" do
      expect { described_class.construct_event(payload, "sha256=deadbeef", %w[whsec_a whsec_b]) }
        .to raise_error(PaymentKit::SignatureVerificationError, /verification failed/)
    end

    it "raises a plain AuthenticationError when no secret is configured" do
      expect { described_class.construct_event(payload, "sha256=#{digest}", nil) }
        .to raise_error(PaymentKit::AuthenticationError, /signing_secret/) { |error|
          expect(error.class).to eq(PaymentKit::AuthenticationError)
        }
    end

    it "raises SignatureVerificationError when the signature header is blank" do
      expect { described_class.construct_event(payload, nil, secret) }
        .to raise_error(PaymentKit::SignatureVerificationError, /signature is missing/)
    end

    it "keeps signature failures rescuable as AuthenticationError" do
      expect { described_class.construct_event(payload, "sha256=deadbeef", secret) }
        .to raise_error(PaymentKit::AuthenticationError)
    end

    it "raises InvalidRequestError when the verified payload is not JSON" do
      bad = "not-json"
      bad_digest = OpenSSL::HMAC.hexdigest("SHA256", secret, bad)
      expect { described_class.construct_event(bad, "sha256=#{bad_digest}", secret) }
        .to raise_error(PaymentKit::InvalidRequestError, /not valid JSON/)
    end

    it "reports a parse failure as such even when several secrets are configured" do
      bad = "not-json"
      bad_digest = OpenSSL::HMAC.hexdigest("SHA256", secret, bad)

      expect { described_class.construct_event(bad, "sha256=#{bad_digest}", ["whsec_other", secret]) }
        .to raise_error(PaymentKit::InvalidRequestError, /not valid JSON/)
    end

    it "accepts a bare hex signature without the sha256= prefix" do
      expect(described_class.construct_event(payload, digest, secret))
        .to eq("id" => "evt_1", "type" => "invoice.paid")
    end
  end
end
