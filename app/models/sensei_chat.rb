# frozen_string_literal: true

class SenseiChat < ActiveRecord::Base
  belongs_to :project, :optional => true
  belongs_to :user, :optional => true
  # Ordering belongs to the association scope: :order is not a valid option on
  # has_many in this Rails version.
  has_many :messages, -> { order(:id => :asc) }, :class_name => 'SenseiChatMessage',
           :foreign_key => :chat_id, :dependent => :destroy

  validates :project_id, :user_id, :presence => true

  # One conversation per user and project, created on first use.
  def self.for(project, user)
    find_or_create_by(:project_id => project.id, :user_id => user.id)
  end
end
