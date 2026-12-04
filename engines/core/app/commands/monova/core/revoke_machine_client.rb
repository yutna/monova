# frozen_string_literal: true

module Monova
  module Core
    # AUTH-03, AUTH-13, DOM-02: revoking a machine client is one use case.
    # The client's revoked_at keeps the first time it was revoked, and every
    # token the client still has open is revoked in the same unit of work.
    class RevokeMachineClient < Command
      def call(principal:, tenant:, machine_client:)
        machine_client.update!(revoked_at: Time.current) if machine_client.revoked_at.nil?
        revoke_tokens_for(machine_client)
        machine_client
      end

      private

      def revoke_tokens_for(machine_client)
        Token.where(machine_client_id: machine_client.id, revoked_at: nil)
          .find_each(&:revoke!)
      end
    end
  end
end
