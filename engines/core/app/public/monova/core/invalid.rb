# frozen_string_literal: true

module Monova
  module Core
    # DOM-06, API-09: a business validation failure, with field errors.
    class Invalid < DomainError
      DEFAULT_CODE = :validation_failed
      STATUS = 422

      # The field errors, a hash of field to messages (API-08).
      attr_reader :errors

      def initialize(code = nil, errors: {})
        super(code)
        @errors = errors
      end
    end
  end
end
