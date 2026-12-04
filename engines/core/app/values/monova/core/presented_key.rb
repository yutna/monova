# frozen_string_literal: true

module Monova
  module Core
    # AUTH-02, AUTH-07, SEC-03: a key a client presents before the tenant
    # is known, such as a machine client's client ID or a sign-in email,
    # can match only when PostgreSQL can hold it. A non-string, a string
    # with a NUL byte, invalid UTF-8 and any other encoding stay out of
    # SQL, so a lookup answers nil instead of raising.
    class PresentedKey < Data.define(:value)
      class << self
        # The value when it can be a key, nil when it cannot.
        def read(value)
          return unless value.is_a?(String)
          return unless value.encoding == Encoding::UTF_8 && value.valid_encoding?

          new(value: value) unless value.include?("\0")
        end
      end
    end
  end
end
