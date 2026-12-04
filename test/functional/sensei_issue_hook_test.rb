# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The issue page hook is two things: a listener registered on Redmine's view
# hook, and a partial that renders pending proposals. Both are checked here.
# Full-page rendering is not used because this Redmine test environment already
# fails its own integration tests at HEAD (an unrelated plugin's Deface override
# references a partial that is missing from the view path).
class SenseiIssueHookTest < ActionController::TestCase
  tests IssuesController

  def setup
    @request.session[:user_id] = 1
    User.current = User.find(1)
    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @controller.instance_variable_set(:@issue, @issue)
    @controller.instance_variable_set(:@project, @project)
  end

  def teardown
    User.current = nil
  end

  def render_partial
    @controller.render_to_string(:partial => 'sensei_proposals/issue_proposals')
  end

  def test_listener_is_registered_on_the_issue_page_hook
    listeners = Redmine::Hook.hook_listeners(:view_issues_show_details_bottom)

    assert listeners.any? { |listener| listener.is_a?(RedmineSensei::Hooks) }
  end

  def test_partial_renders_the_block
    assert_includes render_partial, 'sensei-issue-proposals'
  end

  def test_partial_lists_a_pending_proposal_with_review_buttons
    rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiProposal.create!(:rule => rule, :issue => @issue, :project_id => @issue.project_id,
                           :status => 'pending', :changes => { 'priority_id' => 5 },
                           :baseline => { 'priority_id' => @issue.priority_id })

    html = render_partial

    assert_includes html, 'sensei-proposal-'
    assert_includes html, I18n.t(:button_sensei_approve)
    assert_includes html, I18n.t(:button_sensei_reject)
  end

  def test_partial_is_empty_without_the_project_module
    @project.enabled_module_names = (@project.enabled_module_names - ['sensei']).uniq
    @project.save!

    assert_equal '', render_partial.to_s.strip
  end
end
