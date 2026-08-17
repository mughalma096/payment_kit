# frozen_string_literal: true

require_relative "payment_kit/version"
require_relative "payment_kit/errors"
require_relative "payment_kit/configuration"
require_relative "payment_kit/client"

# Ruby HTTP client for the PaymentKit REST API.
module PaymentKit
  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    def configure
      yield configuration
      configuration
    end

    def reset_configuration!
      @configuration = Configuration.new
    end
  end
end
