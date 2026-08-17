# frozen_string_literal: true

module PaymentKit
  # Prefixes notification names and builds subscription regexes.
  #
  # Events instrument as +payment_kit.<type>+.
  class Namespace
    # +prefix+ is prepended to every event type, and should end with a dot.
    def initialize(prefix)
      @prefix = prefix.to_s
    end

    # The configured prefix, e.g. <tt>"payment_kit."</tt>.
    attr_reader :prefix

    # Returns the fully namespaced notification name for an event type.
    def call(name)
      "#{@prefix}#{name}"
    end

    # +nil+/empty name matches the entire namespace (used by +PaymentKit.all+).
    def to_regexp(name = nil)
      pattern = name.nil? || name.to_s.empty? ? @prefix : "#{@prefix}#{name}"
      /\A#{Regexp.escape(pattern)}/
    end
  end
end
