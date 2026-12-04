# frozen_string_literal: true

class SenseiRun < ActiveRecord::Base
  STATUSES = %w[running succeeded failed skipped].freeze

  belongs_to :rule, :class_name => 'SenseiRule', :optional => true
  belongs_to :issue, :optional => true

  validates :status, :inclusion => { :in => STATUSES }

  scope :newest_first, -> { order(:created_at => :desc) }
end
