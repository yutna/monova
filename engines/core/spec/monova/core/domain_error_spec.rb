# frozen_string_literal: true

require "rails_helper"

RSpec.describe Monova::Core::DomainError do
  describe Monova::Core::Conflict do
    it "defaults to the conflict code and a 409 status", :aggregate_failures do
      error = described_class.new

      expect(error.code).to eq(:conflict)
      expect(error.status).to eq(409)
    end
  end

  describe Monova::Core::Invalid do
    it "defaults to the validation_failed code and a 422 status", :aggregate_failures do
      error = described_class.new

      expect(error.code).to eq(:validation_failed)
      expect(error.status).to eq(422)
    end

    it "carries the field errors it is given" do
      errors = { amount: [ "can't be blank" ] }

      expect(described_class.new(errors: errors).errors).to eq(errors)
    end

    it "has no field errors by default" do
      expect(described_class.new.errors).to eq({})
    end
  end

  describe Monova::Core::NotFound do
    it "defaults to the not_found code and a 404 status", :aggregate_failures do
      error = described_class.new

      expect(error.code).to eq(:not_found)
      expect(error.status).to eq(404)
    end
  end

  it "uses a given engine code instead of the default" do
    error = Monova::Core::Conflict.new(:billing_invoice_already_paid)

    expect(error.code).to eq(:billing_invoice_already_paid)
  end
end
