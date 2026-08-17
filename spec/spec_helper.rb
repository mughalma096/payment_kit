# frozen_string_literal: true

require "payment_kit"

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  # Isolate AS::Notifications subscribers between examples (global backend design).
  config.around do |example|
    original_notifier = ActiveSupport::Notifications.notifier
    ActiveSupport::Notifications.notifier = ActiveSupport::Notifications::Fanout.new
    PaymentKit.reset_configuration!
    PaymentKit.adapter = PaymentKit::NotificationAdapter
    PaymentKit.backend = ActiveSupport::Notifications
    PaymentKit.namespace = PaymentKit::Namespace.new("payment_kit.")
    PaymentKit::Instrumentation.reset!
    example.run
  ensure
    ActiveSupport::Notifications.notifier = original_notifier
    PaymentKit.reset_configuration!
    PaymentKit::Instrumentation.reset!
  end
end
