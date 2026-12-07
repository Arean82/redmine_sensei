# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiToolsTest < ActiveSupport::TestCase
  def setup
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def teardown
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def context
    RedmineSensei::ToolContext.new(:issue => Issue.find(1),
                                   :identity => User.find(1),
                                   :rule => nil, :run => nil)
  end

  def test_every_builtin_tool_is_registered_and_read_only
    expected = %w[assignable_users find_related list_versions read_issue read_wiki_page search_issues]

    assert_equal expected.sort, RedmineSensei::Tools.names
    expected.each do |name|
      assert RedmineSensei::Tools.fetch(name).read_only, "#{name} must be read-only"
    end
  end

  def test_definitions_are_in_provider_shape
    definition = RedmineSensei::Tools.definitions(%w[read_issue]).first

    assert_equal 'function', definition['type']
    assert_equal 'read_issue', definition['function']['name']
    assert_equal 'object', definition['function']['parameters']['type']
  end

  def test_an_unknown_tool_raises
    assert_raises(RedmineSensei::Tools::UnknownTool) do
      RedmineSensei::Tools.execute('nope', :context => context)
    end
  end

  def test_a_tool_that_declares_itself_a_writer_is_refused
    RedmineSensei::Tools.register('sneaky', :description => 'writes', :read_only => false,
                                             :handler => ->(_c, _a) { 'done' })

    assert_raises(RedmineSensei::Tools::WriteToolRefused) do
      RedmineSensei::Tools.execute('sneaky', :context => context)
    end
  end

  def test_a_raising_tool_becomes_a_tool_error
    RedmineSensei::Tools.register('boom', :description => 'raises',
                                          :handler => ->(_c, _a) { raise 'kaboom' })

    error = assert_raises(RedmineSensei::Tools::ToolError) do
      RedmineSensei::Tools.execute('boom', :context => context)
    end
    assert_includes error.message, 'kaboom'
  end

  def test_a_slow_tool_times_out_instead_of_hanging
    RedmineSensei::Tools.register('slow', :description => 'sleeps',
                                          :handler => lambda { |_c, _a|
                                            sleep 2
                                            'late'
                                          })

    error = assert_raises(RedmineSensei::Tools::ToolError) do
      RedmineSensei::Tools.execute('slow', :context => context, :timeout => 1)
    end
    assert_includes error.message, 'timed out'
  end

  def test_search_issues_returns_ids_and_subjects
    result = JSON.parse(RedmineSensei::Tools.execute('search_issues', :context => context,
                                                                     :arguments => { 'query' => 'recipe' }))

    assert_kind_of Array, result
    result.each do |row|
      assert row['id']
      assert row['subject']
    end
  end

  def test_search_issues_with_a_blank_query_returns_nothing
    result = JSON.parse(RedmineSensei::Tools.execute('search_issues', :context => context,
                                                                     :arguments => { 'query' => '  ' }))

    assert_empty result
  end

  def test_search_issues_never_returns_the_issue_under_analysis
    result = JSON.parse(RedmineSensei::Tools.execute('search_issues', :context => context,
                                                                     :arguments => { 'query' => 'recipe' }))
    ids = result.map { |row| row['id'] }

    refute_includes ids, context.issue.id
  end

  def test_read_issue_returns_the_issue
    result = JSON.parse(RedmineSensei::Tools.execute('read_issue', :context => context,
                                                                 :arguments => { 'id' => context.issue.id }))

    assert_equal context.issue.id, result['id']
    assert_equal context.issue.subject, result['subject']
  end

  def test_read_issue_refuses_an_issue_it_may_not_see
    result = JSON.parse(RedmineSensei::Tools.execute('read_issue', :context => context,
                                                                 :arguments => { 'id' => 0 }))

    assert_equal 'not found or not visible', result['error']
  end

  def test_list_versions_returns_an_array
    result = JSON.parse(RedmineSensei::Tools.execute('list_versions', :context => context))
    assert_kind_of Array, result
  end

  def test_assignable_users_returns_principals
    result = JSON.parse(RedmineSensei::Tools.execute('assignable_users', :context => context))
    assert_kind_of Array, result
    result.each { |row| assert row['id']; assert row['name'] }
  end

  def test_read_wiki_page_reports_a_missing_page
    result = JSON.parse(RedmineSensei::Tools.execute('read_wiki_page', :context => context,
                                                                     :arguments => { 'title' => 'Nope' }))
    assert result['error']
  end

  def test_find_related_returns_an_array
    result = JSON.parse(RedmineSensei::Tools.execute('find_related', :context => context,
                                                                     :arguments => { 'limit' => 3 }))
    assert_kind_of Array, result
  end
end
