# frozen_string_literal: true

module Monova
  module Core
    # DOM-06, API-09: the one error path for an expected business failure.
    # A subclass fixes the shared fallback code and the HTTP status; a
    # command may pass an engine code instead.
    class DomainError < StandardError
      # The error code, a symbol from the catalog (API-09).
      attr_reader :code

      def initialize(code = nil)
        @code = (code || self.class::DEFAULT_CODE).to_sym
        super(@code.to_s)
      end

      # The HTTP status the error responder renders (API-08).
      def status
        self.class::STATUS
      end
    end
  end
end
