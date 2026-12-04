# frozen_string_literal: true

module Monova
  module Core
    # AUTH-01, AUTH-03, DATA-03, DATA-07: a token is one opaque bearer
    # string stored only as its keyed digest, with its kind, principal,
    # scopes and lifetime. Row-level security keeps it in its tenant, so the
    # model includes TenantOwned instead of naming a tenant. The plain token
    # is returned once, when it is issued, and no column holds it.
    class Token < ApplicationRecord
      include TenantOwned

      # AUTH-01, DATA-07: the two kinds the table's check constraint allows,
      # declared as an enum whose stored value equals its API value. The
      # validation makes an unknown kind a field error instead of an
      # exception.
      enum :kind, { access: "access", refresh: "refresh" }, validate: true

      # AUTH-03: the lifetimes live in one place. A user's access token lasts
      # 15 minutes, a refresh token 30 days, and a machine client's access
      # token 1 hour.
      ACCESS_LIFETIME = 15.minutes
      REFRESH_LIFETIME = 30.days
      MACHINE_CLIENT_ACCESS_LIFETIME = 1.hour

      # AUTH-03: an application may change the lifetimes above, but no
      # access token may live longer than this, whoever issues it.
      ACCESS_MAX_LIFETIME = 24.hours

      # AUTH-03: a busy client writes last_used_at at most once a minute.
      LAST_USED_INTERVAL = 1.minute

      belongs_to :user, optional: true
      belongs_to :machine_client, optional: true

      # AUTH-01: the plain token is readable only on the object that issued
      # it; no column holds it.
      attr_reader :plain_token

      before_validation :set_default_expires_at, on: :create

      validates :token_digest, presence: true, uniqueness: true
      validates :expires_at, presence: true
      validate :exactly_one_principal
      validate :refresh_belongs_to_a_user
      validate :access_lifetime_within_cap
      validate :user_token_has_client_and_family
      validate :machine_client_token_has_no_client_details
      validate :machine_client_scopes_hold_no_forbidden_scope

      # AUTH-01, AUTH-03: issues a token for one principal. The record holds
      # the digest, and the plain token appears once on #plain_token.
      def self.issue(
        kind:, user: nil, machine_client: nil, scopes: [], client_app_id: nil,
        family_id: nil, expires_at: nil
      )
        opaque = OpaqueToken.generate(kind.to_sym)
        token = new(
          kind: kind.to_s,
          user: user,
          machine_client: machine_client,
          client_app_id: client_app_id,
          family_id: family_id,
          scopes: scopes,
          token_digest: opaque.digest,
          expires_at: expires_at
        )
        token.instance_variable_set(:@plain_token, opaque.value)
        token.save!
        token
      end

      # AUTH-04, AUTH-07: finds a token by the value a client presents,
      # before any tenant is known. The SECURITY DEFINER function behind it
      # returns only the columns authentication needs, so the record is
      # read-only; reload it inside its tenant with #with_tenant to write.
      # A value that is not a token, or a digest that matches no row, answers
      # nil.
      def self.find_by_presented_token(value)
        opaque = OpaqueToken.parse(value)
        return unless opaque

        find_by_sql([ "SELECT * FROM public.core_token_by_digest(?)", opaque.digest ]).first&.tap(&:readonly!)
      end

      # AUTH-03: a token works only while it is neither revoked nor expired.
      def active?
        revoked_at.nil? && expires_at.present? && expires_at.future?
      end

      # AUTH-03: revocation keeps the first time it happened.
      def revoke!
        update!(revoked_at: Time.current) if revoked_at.nil?
        self
      end

      # AUTH-03: writes last_used_at only when the previous write is more
      # than a minute old, so a busy client does not write on every request.
      # A write the database filters out, such as one made outside the
      # token's tenant, raises instead of reporting success.
      def record_use!
        now = Time.current
        return false if last_used_at && last_used_at > now - LAST_USED_INTERVAL

        written = update_column(:last_used_at, now)
        raise ActiveRecord::ReadOnlyRecord, "the token is read-only outside its tenant" unless written

        true
      end

      private

      # AUTH-03: a new token gets the lifetime of its kind and principal.
      def set_default_expires_at
        self.expires_at ||= Time.current + lifetime
      end

      def lifetime
        return REFRESH_LIFETIME if kind == "refresh"
        return MACHINE_CLIENT_ACCESS_LIFETIME if machine_client_id.present?

        ACCESS_LIFETIME
      end

      # AUTH-01, DATA-07: mirrors the check constraint that exactly one of
      # the two principals is set.
      def exactly_one_principal
        return if user_id.present? ^ machine_client_id.present?

        errors.add(:base, "exactly one of user and machine client must be set")
      end

      # AUTH-01, DATA-07: mirrors the check constraint that a refresh token
      # belongs to a user and never to a machine client.
      def refresh_belongs_to_a_user
        return unless kind == "refresh"
        return if user_id.present?

        errors.add(:machine_client_id, "cannot hold a refresh token")
      end

      # AUTH-03, DATA-07: mirrors the check constraint that an access token's
      # expiry is at most 24 hours after it was created, for either
      # principal. A new record has no created_at yet, so it is measured from
      # now; the stored created_at is never earlier than that.
      def access_lifetime_within_cap
        return unless kind == "access"
        return if expires_at.blank?

        issued_at = created_at || Time.current
        return if expires_at <= issued_at + ACCESS_MAX_LIFETIME

        errors.add(:expires_at, "cannot be more than 24 hours after it is created")
      end

      # AUTH-01, DATA-07: mirrors the check constraint that a user's token
      # carries its client app's ID and its family ID.
      def user_token_has_client_and_family
        return if user_id.blank?

        errors.add(:client_app_id, :blank) if client_app_id.blank?
        errors.add(:family_id, :blank) if family_id.blank?
      end

      # AUTH-01, DATA-07: mirrors the check constraint that a machine
      # client's token carries neither a client app nor a family.
      def machine_client_token_has_no_client_details
        return if machine_client_id.blank?

        errors.add(:client_app_id, "must be blank for a machine client") if client_app_id.present?
        errors.add(:family_id, "must be blank for a machine client") if family_id.present?
      end

      # AUTH-13, DATA-07: mirrors the check constraint that a machine
      # client's token holds none of the scopes that manage tokens,
      # memberships or machine clients. A user's token is not limited by it.
      def machine_client_scopes_hold_no_forbidden_scope
        return if machine_client_id.blank?

        (Array(scopes) & MachineClient::FORBIDDEN_SCOPES).each do |scope|
          errors.add(:scopes, "cannot include #{scope}")
        end
      end
    end
  end
end
