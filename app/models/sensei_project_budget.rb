# frozen_string_literal: true

# One row per project that needs its own daily ceiling. Absent means the project
# inherits the plugin budget, which is what every installation had before this
# existed, so nothing changes until an administrator creates a row.
class SenseiProjectBudget < ActiveRecord::Base
  belongs_to :project

  validates :project_id, :presence => true, :uniqueness => true
  validates :daily_call_limit, :daily_token_limit,
            :numericality => { :only_integer => true, :greater_than_or_equal_to => 0 }

  # 0 on both columns means "no project ceiling": the plugin and rule limits still
  # apply, so an empty row cannot accidentally become an allow-all.
  def active?
    daily_call_limit.to_i.positive? || daily_token_limit.to_i.positive?
  end

  def self.for(project)
    return nil if project.nil?

    find_by(:project_id => project.is_a?(Integer) ? project : project.id)
  end
end
