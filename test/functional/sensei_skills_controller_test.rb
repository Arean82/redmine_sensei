# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiSkillsControllerTest < ActionController::TestCase
  tests SenseiSkillsController

  def setup
    @request.session[:user_id] = 1
    RedmineSensei.reset_skills!
  end

  def teardown
    RedmineSensei.reset_skills!
    SenseiSkill.delete_all
    SenseiSkillProject.delete_all
  end

  def test_index_lists_a_code_skill_and_a_database_skill
    RedmineSensei.register_skill('triage', :label => 'Triage')
    SenseiSkill.create!(:key => 'note_writer', :label => 'Note writer', :kind => 'note')

    get :index

    assert_response :success
    assert_select '#sensei-code-skill-triage'
    assert_select 'tr[id^="sensei-database-skill-"]', 1
    assert_includes @response.body, 'Triage'
    assert_includes @response.body, 'Note writer'
  end

  def test_index_says_when_no_tools_exist
    get :index

    assert_response :success
    assert_includes @response.body, I18n.t('label_sensei_no_tools_registered')
  end

  def test_new_renders_the_form
    get :new

    assert_response :success
    assert_select 'input[name="sensei_skill[key]"]'
    assert_select 'select[name="sensei_skill[kind]"]'
    assert_select 'textarea[name="sensei_skill[instruction]"]'
  end

  def test_create_stores_a_database_skill
    post :create, :params => { :sensei_skill => {
      :key => 'triage_note', :label => 'Triage note', :kind => 'note',
      :instruction => 'Write a short note.', :enabled => '1', :read_only => '1',
      :examples => "one\ntwo"
    } }

    assert_redirected_to sensei_skills_path
    skill = SenseiSkill.find_by(:key => 'triage_note')
    assert_equal ['one', 'two'], skill.examples
    assert_equal 'note', skill.kind
  end

  def test_create_refuses_a_key_that_shadows_a_code_skill
    RedmineSensei.register_skill('triage', :label => 'Triage')

    post :create, :params => { :sensei_skill => {
      :key => 'triage', :label => 'Mine', :kind => 'note'
    } }

    assert_response :success
    assert_nil SenseiSkill.find_by(:key => 'triage')
  end

  def test_create_refuses_an_unknown_tool
    post :create, :params => { :sensei_skill => {
      :key => 'with_tool', :label => 'With tool', :kind => 'note',
      :tools => %w[does_not_exist]
    } }

    assert_response :success
    assert_nil SenseiSkill.find_by(:key => 'with_tool')
  end

  def test_update_changes_the_label
    skill = SenseiSkill.create!(:key => 'editme', :label => 'Before', :kind => 'note')

    put :update, :params => { :id => skill.id, :sensei_skill => { :label => 'After', :kind => 'note' } }

    assert_redirected_to sensei_skills_path
    assert_equal 'After', skill.reload.label
  end

  def test_destroy_removes_the_skill
    skill = SenseiSkill.create!(:key => 'goner', :label => 'Goner', :kind => 'note')

    delete :destroy, :params => { :id => skill.id }

    assert_redirected_to sensei_skills_path
    assert_nil SenseiSkill.find_by(:id => skill.id)
  end

  def test_anonymous_is_refused
    @request.session[:user_id] = nil

    get :index

    assert_response :redirect
  end

  def test_a_non_admin_is_refused
    @request.session[:user_id] = 2

    get :index

    assert_response :forbidden
  end

  class FakeClient
    def initialize(content)
      @content = content
    end

    def configured?
      true
    end

    def chat(messages, model: nil, fallback_model: nil, schema: nil, tools: nil)
      RedmineSensei::LlmClient::Response.new(:content => @content, :model => 'fake',
                                             :prompt_tokens => 1, :completion_tokens => 1,
                                             :latency_ms => 1)
    end
  end

  def test_invoke_shows_the_outcome_and_stores_nothing
    RedmineSensei.register_skill('invokable', :label => 'Invokable')
    SenseiSkillProject.replace_for!('invokable', [Issue.find(1).project_id])
    rule = SenseiRule.create!(:name => 'R', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    before = SenseiProposal.count

    # The controller builds its own client, so the only seam to replace is the
    # constructor. Stubbing it keeps the real SkillRunner in place instead of
    # reopening the class, which would leak into every later test.
    RedmineSensei::LlmClient.stubs(:new)
                             .returns(FakeClient.new('{"changes":{"priority_id":6},"rationale":"x"}'))

    post :invoke, :params => { :skill_key => 'invokable', :rule_id => rule.id,
                               :issue_id => Issue.find(1).id }

    assert_response :success
    assert_includes @response.body, 'priority_id'
    assert_equal before, SenseiProposal.count, 'a test invoke must not create a proposal'
  ensure
    rule&.destroy
  end

  def test_invoke_of_an_unknown_skill_is_not_found
    post :invoke, :params => { :skill_key => 'nope', :rule_id => 1, :issue_id => 1 }

    assert_response :not_found
  end

  def test_the_index_lists_skills_with_their_tool_state
    RedmineSensei.register_skill('listed', :label => 'Listed')
    get :index

    assert_response :success
    assert_includes @response.body, 'Listed'
    assert_includes @response.body, I18n.t('label_sensei_no_tools_registered')
  end

  def test_the_projects_screen_lists_projects_with_the_module
    RedmineSensei.register_skill('triage', :label => 'Triage')
    project = Project.find(1)
    project.enabled_module_names = (project.enabled_module_names + ['sensei']).uniq
    project.save!

    get :projects, :params => { :skill_key => 'triage' }

    assert_response :success
    assert_select 'form#sensei-skill-projects-form'
    assert_select "input[type=checkbox][value='#{project.id}']"
  end

  def test_saving_the_selection_replaces_the_stored_set
    RedmineSensei.register_skill('triage', :label => 'Triage')
    SenseiSkillProject.replace_for!('triage', [Project.find(2).id])

    patch :update_projects, :params => { :skill_key => 'triage',
                                         :project_ids => [Project.find(1).id.to_s] }

    assert_redirected_to sensei_skills_path
    assert_equal [Project.find(1).id], SenseiSkillProject.project_ids_for('triage')
  end

  def test_clearing_the_selection_disables_the_skill_everywhere
    RedmineSensei.register_skill('triage', :label => 'Triage')
    SenseiSkillProject.replace_for!('triage', [Project.find(1).id])

    patch :update_projects, :params => { :skill_key => 'triage' }

    assert_equal [], SenseiSkillProject.project_ids_for('triage')
    refute SenseiSkillProject.enabled?('triage', Project.find(1))
  end

  def test_an_unknown_skill_key_is_not_found_on_the_projects_screen
    get :projects, :params => { :skill_key => 'nope' }

    assert_response :not_found
  end

  # The gate the invariant promises: a registered skill is unusable in a project
  # that never enabled it.
  def test_invoke_refuses_a_skill_the_project_did_not_enable
    RedmineSensei.register_skill('invokable', :label => 'Invokable')
    rule = SenseiRule.create!(:name => 'R', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])

    post :invoke, :params => { :skill_key => 'invokable', :rule_id => rule.id,
                               :issue_id => Issue.find(1).id }

    assert_response :success
    assert_includes @response.body, 'not enabled for the project'
  ensure
    rule&.destroy
  end


  # The alignment: `use_sensei_chat` grants the Ask panel only. Test invoke lives
  # on the admin skills screen, renders that layout and sends an arbitrary issue's
  # text to the provider, so a project member is refused even when they hold the
  # chat permission.
  def test_a_member_with_the_chat_permission_cannot_test_invoke
    project = Project.find(1)
    project.enabled_module_names = (project.enabled_module_names + ['sensei']).uniq
    project.save!
    RedmineSensei.register_skill('invokable', :label => 'Invokable')
    rule = SenseiRule.create!(:name => 'R', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    role = Role.create!(:name => 'Chat only', :permissions => %i[view_project use_sensei_chat])
    member = Member.find_by!(:project_id => project.id, :user_id => 2)
    member.roles = member.roles.to_a + [role]
    member.save!
    @request.session[:user_id] = 2

    assert User.find(2).allowed_to?(:use_sensei_chat, project), 'precondition'

    post :invoke, :params => { :skill_key => 'invokable', :rule_id => rule.id,
                               :issue_id => Issue.find(1).id }

    assert_response :forbidden
  ensure
    if member
      member.reload
      member.roles = member.roles.to_a.reject { |candidate| candidate.name == 'Chat only' }
      member.save!
    end
    role&.destroy
    rule&.destroy
  end

end
