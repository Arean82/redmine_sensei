# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiExtensionsTest < ActiveSupport::TestCase
  fixtures :projects, :users, :issues, :trackers, :issue_statuses, :enumerations

  def test_encrypt_and_decrypt_api_key
    encrypted = RedmineSensei.encrypt_api_key('sk-test-12345')
    assert encrypted.start_with?('enc:')
    assert_equal 'sk-test-12345', RedmineSensei.decrypt_api_key(encrypted)
    assert_equal 'plain-key', RedmineSensei.decrypt_api_key('plain-key')
  end

  def test_report_service_generates_metrics_and_summary
    project = Project.find(1)
    result = RedmineSensei::ReportService.new(project, :days => 7).generate
    assert result[:metrics].key?(:open_issues)
    assert result[:metrics].key?(:overdue_issues)
    assert result[:metrics].key?(:hours_logged)
    assert result[:summary].present?
  end

  def test_completions_and_reports_controllers_exist
    assert defined?(SenseiCompletionsController)
    assert defined?(SenseiReportsController)
  end
end
