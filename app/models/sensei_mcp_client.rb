# frozen_string_literal: true

require 'securerandom'
require 'digest'

# An OAuth2 client registered through dynamic client registration. Only the hash
# of the secret is kept, so a database dump cannot be replayed against the MCP
# endpoint; the plaintext is returned once, at registration.
class SenseiMcpClient < ActiveRecord::Base
  TOKEN_LIFETIME = 3600

  validates :client_id, :secret_hash, :presence => true
  validates :client_id, :uniqueness => true

  def self.register!(name)
    client = create!(:client_id => SecureRandom.hex(16),
                     :secret_hash => Digest::SHA256.hexdigest(SecureRandom.hex(24)),
                     :name => name.to_s,
                     :created_at => Time.current)
    secret = SecureRandom.hex(24)
    client.update!(:secret_hash => Digest::SHA256.hexdigest(secret))
    [client, secret]
  end

  def self.authenticate(client_id, secret)
    client = find_by(:client_id => client_id.to_s)
    return nil if client.nil?

    expected = client.secret_hash.to_s
    given = Digest::SHA256.hexdigest(secret.to_s)
    return nil unless expected.bytesize == given.bytesize
    return nil unless secure_compare(expected, given)

    client
  end

  def self.secure_compare(left, right)
    return false unless left.bytesize == right.bytesize

    result = 0
    left.bytes.each_with_index { |byte, index| result |= byte ^ right.bytes[index] }
    result.zero?
  end

  def issue_token!
    raw = SecureRandom.hex(32)
    SenseiMcpAccessToken.create!(:token_hash => Digest::SHA256.hexdigest(raw),
                                 :client_id => client_id,
                                 :expires_at => Time.current + TOKEN_LIFETIME,
                                 :created_at => Time.current)
    [raw, TOKEN_LIFETIME]
  end
end
