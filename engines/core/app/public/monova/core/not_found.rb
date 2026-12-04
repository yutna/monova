# frozen_string_literal: true

module Monova
  module Core
    # DOM-06, API-09: a referenced record the caller may not see.
    class NotFound < DomainError
      DEFAULT_CODE = :not_found
      STATUS = 404
    end
  end
end
