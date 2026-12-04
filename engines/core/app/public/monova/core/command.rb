# frozen_string_literal: true

module Monova
  module Core
    # DOM-04: the entry point every command shares. A subclass defines only
    # `#call`; `.call` builds one instance and asks it to run the use case.
    # It handles no tenant of its own: the caller's unit of work owns the
    # transaction (DOM-05).
    class Command
      def self.call(**kwargs)
        new.call(**kwargs)
      end

      def call(...)
        raise NotImplementedError, "#{self.class} must define #call"
      end
    end
  end
end
