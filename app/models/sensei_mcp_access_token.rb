# frozen_string_literal: true

require 'digest'

# A bearer token issued by the client-credentials grant. Stored hashed, so the
# value in the database cannot be used as a credential.
class SenseiMcpAccessToken < ActiveRecord::Base
  validates :token_hash, :client_id, :expires_at, :presence => true
  validates :token_hash, :uniqueness => true

  scope :live, -> { where('expires_at > ?', Time.current) }

  def self.for(raw_token)
    text = raw_token.to_s.strip
    return nil if text.empty?

    live.find_by(:token_hash => Digest::SHA256.hexdigest(text))
  end
end
