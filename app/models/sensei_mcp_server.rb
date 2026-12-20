# frozen_string_literal: true

# One external MCP server the plugin may consume. Stored as rows rather than
# settings so an installation can point at several servers, each with its own
# credential, prefix and transport.
class SenseiMcpServer < ActiveRecord::Base
  TRANSPORTS = %w[http stdio].freeze

  validates :name, :presence => true, :length => { :maximum => 100 }, :uniqueness => true
  validates :transport, :presence => true, :inclusion => { :in => TRANSPORTS }
  validates :prefix, :length => { :maximum => 40 }
  validates :cache_minutes, :timeout, :numericality => { :only_integer => true, :greater_than => 0 }
  validate :url_required_for_http
  validate :command_required_for_stdio
  validate :name_must_use_safe_characters
  validate :prefix_must_be_unique

  scope :enabled, -> { where(:enabled => true) }
  scope :ordered, -> { order(:name) }

  def arguments
    list = parse_list(self[:arguments])
    list
  end

  def arguments=(value)
    self[:arguments] = Array(value).reject { |item| item.to_s.strip.empty? }.to_json
  end

  def token_plain
    RedmineSensei.decrypt_api_key(self[:token].to_s)
  end

  def token_plain=(value)
    text = value.to_s.strip
    self[:token] = text.empty? ? nil : RedmineSensei.encrypt_api_key(text)
  end

  def http?
    transport.to_s == 'http'
  end

  def stdio?
    transport.to_s == 'stdio'
  end

  private

  def url_required_for_http
    return unless http?
    return if url.to_s.strip.present?

    errors.add(:url, :blank)
  end

  def command_required_for_stdio
    return unless stdio?
    return if command.to_s.strip.present?

    errors.add(:command, :blank)
  end

  # Two servers sharing a prefix register the same tool names, and the registry
  # keeps the last one, so the first server's tools would silently disappear.
  def prefix_must_be_unique
    value = prefix.to_s
    return if value.empty?

    scope = SenseiMcpServer.where(:prefix => value)
    scope = scope.where.not(:id => id) if id
    errors.add(:prefix, :taken) if scope.exists?
  end

  # The name becomes part of every tool name, so it must survive that use.
  def name_must_use_safe_characters
    text = name.to_s
    return if text.empty?

    allowed = ('a'..'z').to_a + ('A'..'Z').to_a + ('0'..'9').to_a + %w[- _]
    bad = text.each_char.reject { |char| allowed.include?(char) }
    errors.add(:name, :invalid) unless bad.empty?
  end

  def parse_list(payload)
    return [] if payload.to_s.strip.empty?

    parsed = JSON.parse(payload.to_s)
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end
end
