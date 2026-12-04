# frozen_string_literal: true

class SenseiRule < ActiveRecord::Base
  EVENTS = %w[issue_created issue_updated].freeze

  belongs_to :project, :optional => true
  belongs_to :author, :class_name => 'User', :optional => true
  has_many :proposals, :class_name => 'SenseiProposal', :foreign_key => :rule_id,
           :dependent => :destroy
  has_many :runs, :class_name => 'SenseiRun', :foreign_key => :rule_id, :dependent => :destroy

  validates :name, :presence => true, :length => { :maximum => 255 }
  validates :trigger_event, :presence => true, :inclusion => { :in => EVENTS }
  validates :instruction, :presence => true
  validate :must_allow_at_least_one_field

  scope :enabled, -> { where(:enabled => true) }
  # Callers pass :created or :updated, the two things a save can be; the stored
  # event name adds the "issue_" prefix once, here, so the strings in the
  # database and the strings in the hook cannot drift apart.
  scope :for_event, ->(event) { where(:trigger_event => "issue_#{event}") }
  scope :for_project, ->(project) { where(:project_id => [nil, project&.id].uniq) }

  def allowed_fields
    parse_list(self[:allowed_fields])
  end

  def last_run
    runs.order(:id => :desc).first
  end

  def allowed_fields=(value)
    list = Array(value).map(&:to_s) & RedmineSensei::FIELDS
    self[:allowed_fields] = list.to_json
  end

  # event is :created or :updated, decided by the hook that saw the save. It is
  # passed in rather than inferred, because a rule is evaluated later by a job
  # that loads the issue fresh and cannot know how it was saved.
  def applies_to?(issue, event)
    return false unless enabled?
    return false unless issue && issue.project
    return false if project_id && project_id != issue.project_id

    trigger_event == "issue_#{event}"
  end

  private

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
