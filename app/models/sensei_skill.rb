# frozen_string_literal: true

# An administrator-defined skill. Validated here as well as in the registry so the
# form reports the problem in place instead of raising on save.
class SenseiSkill < ActiveRecord::Base
  validates :key, :presence => true, :uniqueness => true
  validate :key_must_use_safe_characters
  validates :label, :presence => true, :length => { :maximum => 255 }
  validates :kind, :presence => true, :inclusion => { :in => RedmineSensei::SkillRegistry::KINDS }

  validate :must_not_shadow_a_code_skill
  validate :tools_must_exist

  scope :enabled, -> { where(:enabled => true) }

  def tools
    parse_list(self[:tools_payload])
  end

  def tools=(value)
    self[:tools_payload] = Array(value).reject { |name| name.to_s.strip.empty? }.to_json
  end

  def examples
    parse_list(self[:examples_payload])
  end

  # The form posts one example per line as a single string; the API may post an
  # array. Both end up as a list.
  def examples=(value)
    lines = value.is_a?(String) ? value.split("\n") : Array(value)
    self[:examples_payload] = lines.map(&:to_s).reject { |line| line.strip.empty? }.to_json
  end

  private

  def parse_list(value)
    return [] if value.blank?

    parsed = JSON.parse(value)
    parsed.is_a?(Array) ? parsed.map(&:to_s) : []
  rescue JSON::ParserError
    []
  end

  # Character check instead of a regular expression, per this project's rule.
  def key_must_use_safe_characters
    return if key.blank?

    allowed = 'abcdefghijklmnopqrstuvwxyz0123456789_.-'
    bad = key.each_char.reject { |char| allowed.include?(char) }.uniq
    return if bad.empty?

    errors.add(:key, "may only contain a-z, 0-9, dot, dash and underscore (found #{bad.join(' ')})")
  end

  def must_not_shadow_a_code_skill
    return if key.blank?

    shadowed = RedmineSensei::SkillRegistry.code_skills.key?(key.to_s)
    errors.add(:key, 'is already provided by a registered plugin') if shadowed
  end

  def tools_must_exist
    RedmineSensei::Tools.assert_known!(tools)
  rescue RedmineSensei::Tools::UnknownTool => e
    errors.add(:tools_payload, e.message)
  end
end
