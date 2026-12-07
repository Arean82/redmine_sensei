# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiEvaluationTest < ActiveSupport::TestCase
  def cases_path
    File.expand_path('../fixtures/evaluation/cases.yml', __dir__)
  end

  def test_every_recorded_case_passes
    results = RedmineSensei::Evaluation.new(cases_path).run
    failures = results.reject(&:passed)

    assert_equal 5, results.length
    assert_empty failures.map { |result| "#{result.name}: #{result.detail}" }
  end

  def test_a_mismatched_expectation_is_reported_not_raised
    entry = YAML.load_file(cases_path).first
    entry['expect'] = { 'proposal_status' => 'applied' }

    result = RedmineSensei::Evaluation.new(cases_path).run_case(entry)

    refute result.passed
    assert_includes result.detail, 'expected proposal applied'
  end

  def test_a_missing_issue_is_reported
    entry = YAML.load_file(cases_path).first
    entry['issue_id'] = 0

    result = RedmineSensei::Evaluation.new(cases_path).run_case(entry)

    refute result.passed
    assert_includes result.detail, 'issue not found'
  end
end
