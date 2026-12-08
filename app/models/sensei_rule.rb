# frozen_string_literal: true

class SenseiRule < ActiveRecord::Base
  # issue_created / issue_updated fire from the save hooks; issue_scheduled is
  # swept by ScheduledSweepJob on issues that have not moved.
  EVENTS = %w[issue_created issue_updated issue_scheduled].freeze

  # What a rule produces. field_edit is the original behaviour and stays the
  # default; the others are only reachable once their pipeline exists, and the
  # validation below is what stops a half-built kind from being stored.
  KINDS = %w[field_edit note report classification].freeze
  DEFAULT_KIND = 'field_edit'

  belongs_to :project, :optional => true
  belongs_to :author, :class_name => 'User', :optional => true
  has_many :proposals, :class_name => 'SenseiProposal', :foreign_key => :rule_id,
           :dependent => :destroy
  has_many :runs, :class_name => 'SenseiRun', :foreign_key => :rule_id, :dependent => :destroy

  validates :name, :presence => true, :length => { :maximum => 255 }
  validates :daily_call_limit, :daily_token_limit,
            :numericality => { :only_integer => true, :greater_than_or_equal_to => 0 }
  validates :stale_days, :cooldown_days,
            :numericality => { :only_integer => true, :greater_than => 0 }
  validates :trigger_event, :presence => true, :inclusion => { :in => EVENTS }
  validates :kind, :presence => true, :inclusion => { :in => KINDS }
  validates :target_type, :presence => true, :inclusion => { :in => RedmineSensei::TARGETS }
  validate :fields_must_match_target
  validates :version, :numericality => { :only_integer => true, :greater_than => 0 }
  validates :instruction, :presence => true
  validate :must_allow_at_least_one_field
  # Checked only when the binding is set or changed: a rule whose skill came from a
  # plugin that has since been removed must still be editable, or an administrator
  # could not even clear the field.
  validate :skill_must_exist, :if => lambda { skill_key.present? && (new_record? || skill_key_changed?) }

  scope :enabled, -> { where(:enabled => true) }
  # Callers pass :created or :updated, the two things a save can be; the stored
  # event name adds the "issue_" prefix once, here, so the strings in the
  # database and the strings in the hook cannot drift apart.
  #
  # A manual or scheduled run is not a trigger: it applies every rule, so the
  # scope is deliberately unfiltered for those two reasons.
  scope :for_event, ->(event) {
    RedmineSensei.manual_event?(event) ? all : where(:trigger_event => "issue_#{event}")
  }
  scope :for_project, ->(project) { where(:project_id => [nil, project&.id].uniq) }

  def allowed_fields
    parse_list(self[:allowed_fields])
  end

  def project_target?
    target_type == 'project'
  end

  # What this rule writes to: the issue under analysis, or its project. The policy
  # and the applier both read this rather than guessing from the field names.
  def target_label
    project_target? ? 'project' : 'issue'
  end

  # Tools this rule's skill may call, as plain names. Empty means the rule runs
  # with the built-in prompt and no tool loop, which is what every rule does now.
  def tools
    parse_list(self[:tools_payload])
  end

  def tools=(value)
    self[:tools_payload] = value.to_a.to_json
  end

  # Declared parameters for an on-demand run. Not read by the pipeline yet; the
  # column exists so a skill can be defined before the invoker ships.
  def inputs
    return {} if inputs_payload.blank?

    parsed = JSON.parse(inputs_payload)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  def inputs=(value)
    self[:inputs_payload] = (value || {}).to_json
  end

  def skill?
    skill_key.present?
  end

  # The skill this rule is bound to, or nil. Cached for the life of the instance
  # because an analysis reads it once per run.
  def skill
    return nil unless skill?
    return @skill if defined?(@skill)

    @skill = RedmineSensei.skill?(skill_key) ? RedmineSensei.skill(skill_key) : nil
  end

  # A bound skill supplies the instruction; the rule still supplies the field
  # whitelist, because that is what the reviewer reads before approving. Without a
  # binding this is the rule's own instruction, exactly as before.
  def effective_instruction
    bound = skill
    return instruction.to_s if bound.nil?

    bound.instruction.presence || instruction.to_s
  end

  # Tools are the union: the skill declares what it needs, and a rule may add its
  # own without editing shared code.
  def effective_tools
    bound = skill
    return tools if bound.nil?

    (tools + bound.tools).uniq
  end

  def last_run
    runs.order(:id => :desc).first
  end

  # Filters against the fields that can actually be written: the base fields and
  # issue custom fields that still exist. Anything else is discarded, so a stale
  # id in the form cannot resurrect a deleted custom field.
  # Kept permissive on purpose: the list is filtered to fields that exist for
  # either target, so switching the target does not silently erase a selection.
  # `fields_must_match_target` is what rejects a real mismatch, with a message.
  def allowed_fields=(value)
    list = Array(value).map(&:to_s).select { |field| RedmineSensei.valid_field_for_any_target?(field) }
    self[:allowed_fields] = list.to_json
  end

  def scheduled?
    trigger_event == 'issue_scheduled'
  end

  # Last time this rule produced a proposal on the issue, used for the cooldown.
  def last_proposed_at(issue)
    proposals.where(:issue_id => issue.id).maximum(:created_at)
  end

  def custom_fields
    allowed_fields.filter_map { |field| RedmineSensei.custom_field_for(field) }
  end

  # event is :created or :updated, decided by the hook that saw the save, or
  # :manual/:scheduled for a run somebody asked for. It is passed in rather than
  # inferred, because a rule is evaluated later by a job that loads the issue
  # fresh and cannot know how it was saved.
  def applies_to?(issue, event)
    return false unless enabled?
    return false unless issue && issue.project
    return false if project_id && project_id != issue.project_id
    return true if RedmineSensei.manual_event?(event)

    trigger_event == "issue_#{event}"
  end

  private

  # An issue rule may not carry a project field and a project rule may not carry an
  # issue field: the applier writes to exactly one target, and a field belonging to
  # the other one would be dropped by that target's safe_attributes — a proposal
  # that can never be applied.
  def fields_must_match_target
    return if allowed_fields.empty?

    wrong = if project_target?
              allowed_fields.reject { |field| RedmineSensei.valid_project_field?(field) }
            else
              allowed_fields.reject { |field| RedmineSensei.valid_field?(field) }
            end
    return if wrong.empty?

    errors.add(:allowed_fields, "cannot write #{wrong.join(', ')} to a #{target_label}")
  end

  def skill_must_exist
    return if RedmineSensei.skill?(skill_key)

    errors.add(:skill_key, "does not name a registered skill (#{skill_key})")
  end

  def must_allow_at_least_one_field
    errors.add(:allowed_fields, :blank) if allowed_fields.empty?
  end

  def parse_list(value)
    return [] if value.blank?

    parsed = JSON.parse(value)
    parsed.is_a?(Array) ? parsed.map(&:to_s) : []
  rescue JSON::ParserError
    []
  end
end
