# frozen_string_literal: true

require "openssl"
require "securerandom"

module Monova
  module Core
    # AUTH-01, AUTH-02: an access or refresh token, a machine client's
    # public ID and its secret are a fixed, recognisable prefix followed by
    # at least 32 random bytes in base58. A token or a secret is stored only
    # as its keyed digest, so its string appears once and is never logged;
    # the client ID is public and stored as it is.
    class OpaqueToken < Data.define(:kind, :value)
      PREFIXES = {
        access: "monova_at_",
        refresh: "monova_rt_",
        machine_client: "monova_mc_",
        client_secret: "monova_cs_"
      }.freeze

      # The Bitcoin base58 alphabet: no 0, O, I or l, so a scanner or a
      # reader cannot confuse the characters.
      BASE58_ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
      BASE58_BASE = BASE58_ALPHABET.length
      RANDOM_BYTES = 32

      class << self
        # AUTH-01: a fresh token of the kind, with 256 random bits behind the
        # prefix.
        def generate(kind)
          prefix = PREFIXES[kind]
          raise ArgumentError, "unknown token kind: #{kind.inspect}" unless prefix

          new(kind: kind, value: prefix + base58(SecureRandom.random_bytes(RANDOM_BYTES)))
        end

        # AUTH-01: the kind comes from the prefix. A value that is not a
        # string, an empty string or an unknown prefix is not a token, so the
        # answer is nil and never an exception.
        def parse(value)
          return unless value.is_a?(String)

          kind, prefix = PREFIXES.find { |_, candidate| value.start_with?(candidate) }
          new(kind: kind, value: value) if prefix
        end

        # AUTH-01, DATA-12: the digest stored in place of the token, keyed so
        # that a copy of the database alone cannot be turned into a token.
        def digest(value)
          OpenSSL::HMAC.hexdigest("SHA256", digest_key, value)
        end

        private

        # Base58 is a positional number system. A leading zero byte has no
        # value in the number, so each one becomes a leading "1", which keeps
        # every random byte recoverable.
        def base58(bytes)
          leading_zeros = bytes.each_byte.take_while(&:zero?).length
          number = bytes.unpack1("H*").to_i(16)
          encoded = +""

          while number.positive?
            number, remainder = number.divmod(BASE58_BASE)
            encoded.prepend(BASE58_ALPHABET[remainder])
          end

          ("1" * leading_zeros) + encoded
        end

        # SEC-07: development and test set a fixed, non-secret key in their
        # environment file; production reads it from credentials.
        def digest_key
          key = Rails.application.config.x.core.token_digest_key.presence ||
                Rails.application.credentials.dig(:core, :token_digest_key)
          key.presence || raise(KeyError, "core.token_digest_key is not configured")
        end
      end

      def initialize(kind:, value:)
        prefix = PREFIXES[kind]
        raise ArgumentError, "unknown token kind: #{kind.inspect}" unless prefix
        raise ArgumentError, "value does not start with #{prefix}" unless value.is_a?(String) && value.start_with?(prefix)

        super
      end

      # AUTH-01, DATA-13: a logged or reported token shows its kind and
      # prefix only, so the random part never reaches a log or an error
      # report. The value stays readable in full through #value.
      def inspect
        "#<#{self.class.name} kind=#{kind.inspect} prefix=#{PREFIXES.fetch(kind).inspect}>"
      end

      # Data defines #to_s as an alias of its own #inspect, so the override
      # above does not reach it; point #to_s at the override explicitly.
      alias_method :to_s, :inspect

      def digest
        self.class.digest(value)
      end
    end
  end
end
