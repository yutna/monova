# frozen_string_literal: true

module Monova
  module Core
    # AUTH-02, AUTH-13, DATA-03, DATA-07: a machine client is one tenant's
    # integration. Row-level security keeps it in its tenant, so the model
    # includes TenantOwned instead of naming a tenant. The client ID is
    # public; the secret is stored only as a keyed digest and is returned in
    # plain text once, when it is created or rotated.
    class MachineClient < ApplicationRecord
      include TenantOwned

      # AUTH-02, SEC-07: a rotation may keep the previous secret valid for at
      # most 7 days. A secret that may have leaked is rotated with no overlap.
      MAX_SECRET_OVERLAP = 7.days

      # AUTH-13: a machine client and its tokens never hold the scopes that
      # manage tokens, memberships or machine clients. The check constraints
      # on both tables refuse them too.
      FORBIDDEN_SCOPES = %w[
        core:tokens:read
        core:tokens:write
        core:memberships:read
        core:memberships:write
        core:machine_clients:read
        core:machine_clients:write
      ].freeze

      belongs_to :owner_membership, class_name: "Monova::Core::Membership", optional: true

      # AUTH-02: the plain secret is readable only on the object that created
      # or rotated it; no column holds it.
      attr_reader :secret

      before_validation :generate_credentials, on: :create

      validates :client_id, presence: true, uniqueness: true
      validates :name, presence: true
      validates :secret_digest, presence: true
      validate :previous_secret_pair
      validate :scopes_hold_no_forbidden_scope

      # AUTH-04, AUTH-07: finds a machine client by the client ID it presents
      # before any tenant is known. The SECURITY DEFINER function behind it
      # returns only the columns authentication needs, so the record is
      # read-only; reload it inside its tenant with #with_tenant to write. A
      # value outside the key's format, or a client ID that matches no row,
      # answers nil.
      def self.find_by_presented_client_id(value)
        key = PresentedKey.read(value)
        return unless key

        find_by_sql([ "SELECT * FROM public.core_machine_client_by_client_id(?)", key.value ]).first&.tap(&:readonly!)
      end

      # AUTH-02: returns a new plain secret and keeps the old digest valid
      # until the expiry the caller passes. No expiry means no overlap, which
      # is what a secret that may have leaked gets (SEC-07).
      def rotate_secret!(expires_at: nil)
        if expires_at && expires_at > MAX_SECRET_OVERLAP.from_now
          raise ArgumentError, "the previous secret may last at most 7 days"
        end

        rotated = OpaqueToken.generate(:client_secret)
        update!(
          previous_secret_digest: expires_at ? secret_digest : nil,
          previous_secret_expires_at: expires_at,
          secret_digest: rotated.digest
        )
        @secret = rotated.value
        self
      end

      # AUTH-02, AUTH-13: while the client is revoked, neither its current
      # nor its previous secret matches. Otherwise the current secret always
      # matches and the previous one matches until its expiry. Any other
      # value, including a non-string, is an answer of false and never an
      # exception.
      def secret_matches?(candidate)
        return false if revoked_at.present?
        return false unless candidate.is_a?(String) && secret_digest.present?

        digest = OpaqueToken.digest(candidate)
        return true if secure_equal?(secret_digest, digest)
        return false unless previous_secret_expires_at&.future?

        secure_equal?(previous_secret_digest, digest)
      end

      private

      # AUTH-02: a new client gets its public ID and its secret in AUTH-01's
      # format, and only the secret's digest is stored.
      def generate_credentials
        self.client_id = OpaqueToken.generate(:machine_client).value if client_id.blank?
        return if secret_digest.present?

        token = OpaqueToken.generate(:client_secret)
        self.secret_digest = token.digest
        @secret = token.value
      end

      # AUTH-13, DATA-07: mirrors the check constraint that a machine client
      # holds none of the scopes that manage tokens, memberships or machine
      # clients.
      def scopes_hold_no_forbidden_scope
        (Array(scopes) & FORBIDDEN_SCOPES).each do |scope|
          errors.add(:scopes, "cannot include #{scope}")
        end
      end

      # DATA-07: mirrors the check constraint that the previous digest and its
      # expiry are either both set or both null.
      def previous_secret_pair
        return if previous_secret_digest.nil? == previous_secret_expires_at.nil?

        if previous_secret_digest.nil?
          errors.add(:previous_secret_digest, :blank)
        else
          errors.add(:previous_secret_expires_at, :blank)
        end
      end

      def secure_equal?(stored, candidate)
        stored.present? && ActiveSupport::SecurityUtils.secure_compare(stored, candidate)
      end
    end
  end
end
