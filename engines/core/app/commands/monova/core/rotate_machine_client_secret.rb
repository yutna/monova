# frozen_string_literal: true

module Monova
  module Core
    # AUTH-02, AUTH-03, AUTH-13, DOM-02: rotating a machine client's secret
    # is one use case. It replaces the secret, revokes every token the client
    # still has open, and returns the client whose new plain secret is
    # readable once. A revoked client is refused, and so is an overlap longer
    # than 7 days, before anything changes.
    class RotateMachineClientSecret < Command
      def call(principal:, tenant:, machine_client:, previous_secret_expires_at: nil)
        if machine_client.revoked_at.present?
          raise Conflict, :core_machine_client_revoked
        end

        check_overlap!(previous_secret_expires_at)
        machine_client.rotate_secret!(expires_at: previous_secret_expires_at)
        revoke_tokens_for(machine_client)
        machine_client
      end

      private

      def check_overlap!(expires_at)
        return if expires_at.nil?
        return if expires_at <= MachineClient::MAX_SECRET_OVERLAP.from_now

        raise Invalid.new(errors: {
          previous_secret_expires_at: [ "must be at most 7 days from now" ]
        })
      end

      def revoke_tokens_for(machine_client)
        Token.where(machine_client_id: machine_client.id, revoked_at: nil)
          .find_each(&:revoke!)
      end
    end
  end
end
