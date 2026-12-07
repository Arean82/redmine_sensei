# frozen_string_literal: true

# Enables one registered skill inside one project.
class SenseiSkillProject < ActiveRecord::Base
  belongs_to :project, :optional => true

  validates :skill_key, :presence => true
  validates :project_id, :presence => true, :uniqueness => { :scope => :skill_key }

  # Skills this project may use, intersected with the ones still registered: a
  # skill deleted from the registry stops being available without a cleanup.
  def self.enabled_keys(project)
    return [] if project.nil?

    keys = where(:project_id => project.id).pluck(:skill_key)
    keys.select { |key| RedmineSensei.skill?(key) }
  end

  # The gate every use of a skill goes through. A row is the permission, so a
  # skill that was never listed is not usable anywhere.
  def self.enabled?(key, project)
    return false if project.nil? || key.to_s.empty?

    where(:project_id => project.id, :skill_key => key.to_s).exists?
  end

  def self.project_ids_for(key)
    where(:skill_key => key.to_s).order(:project_id).pluck(:project_id)
  end

  # The screen posts the whole selection, so the stored set is replaced rather
  # than merged: unticking a project has to remove it.
  def self.replace_for!(key, project_ids)
    normalised = Array(project_ids).map { |id| id.to_i }.reject(&:zero?).uniq
    transaction do
      where(:skill_key => key.to_s).delete_all
      normalised.each { |project_id| create!(:skill_key => key.to_s, :project_id => project_id) }
    end
    normalised
  end
end
