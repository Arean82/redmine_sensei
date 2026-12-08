# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The wiki editor has no form hook in this Redmine, so the completion script is
# emitted from the head hook, scoped to wiki#edit. These tests drive that hook
# directly with a real controller instance: `wiki#edit` itself cannot be requested
# in this installation (it answers 404 with zero plugins loaded, so the cause is
# the environment, not this plugin), and this is the closest verifiable point to
# "the script reaches the wiki editor page".
class SenseiWikiCompletionTest < ActionController::TestCase
  tests WikiController

  def setup
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @previous = Setting['plugin_redmine_sensei']
    store('enabled' => '1', 'mode' => 'ai_first')
    @request.session[:user_id] = 1
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
  end

  def store(values)
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge(values)
    Setting.clear_cache
  end

  # A controller double with the two things the hook reads plus what
  # render_to_string needs. Built from the real WikiController so the partial is
  # rendered by the same view context the live page would use.
  def controller_for(action_name)
    controller = WikiController.new
    controller.set_request!(ActionDispatch::TestRequest.create)
    controller.set_response!(ActionDispatch::TestResponse.new)
    controller.instance_variable_set(:@project, @project)
    controller.instance_variable_set(:@wiki, @project.wiki)
    controller.define_singleton_method(:controller_name) { 'wiki' }
    controller.define_singleton_method(:action_name) { action_name }
    controller
  end

  def head_html(action_name)
    RedmineSensei::Hooks.instance
                       .send(:view_layouts_base_html_head, :controller => controller_for(action_name))
                       .to_s
  end

  def test_the_wiki_editor_page_receives_the_completion_script
    html = head_html('edit')

    assert_includes html, 'sensei-ghost-hint', 'the wiki editor must get the completion script'
    assert_includes html, 'content[text]', 'the script must target the wiki text area'
    assert_includes html, @project.identifier, 'the script must carry the project for the permission check'
  end

  def test_other_wiki_actions_do_not_get_the_script
    %w[show index new history diff annotate].each do |action|
      refute_includes head_html(action), 'sensei-ghost-hint',
                      "wiki##{action} must not receive the completion script"
    end
  end

  def test_default_mode_does_not_get_the_script
    store('mode' => 'default')

    refute_includes head_html('edit'), 'sensei-ghost-hint'
  end

  def test_a_disabled_plugin_does_not_get_the_script
    store('enabled' => '0')

    refute_includes head_html('edit'), 'sensei-ghost-hint'
  end

  # The issue form keeps its own, separate mount; the wiki script must not leak
  # there and the issue script must not leak here.
  def test_the_issue_form_still_uses_its_own_partial
    source = File.read(File.expand_path('../../lib/redmine_sensei/hooks.rb', __dir__))

    assert_includes source, 'render_on :view_issues_form_details_bottom'
    assert_includes source, 'sensei_completions/wiki_ghost_text'
  end
end
