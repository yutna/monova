# frozen_string_literal: true

module Monova
  module Core
    # DOM-06, API-09: a state conflict, such as an already-paid invoice.
    class Conflict < DomainError
      DEFAULT_CODE = :conflict
      STATUS = 409
    end
  end
end
