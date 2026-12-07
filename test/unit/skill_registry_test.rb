# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiSkillRegistryTest < ActiveSupport::TestCase
  def setup
    RedmineSensei.reset_skills!
  end

  def teardown
    RedmineSensei.reset_skills!
  end

  def register(key, **options)
    RedmineSensei.register_skill(key, **{ :label => key.to_s.humanize }.merge(options))
  end

  def test_a_registered_skill_is_frozen_and_findable
    register('triage', :description => 'Sort it out', :tools => [])

    skill = RedmineSensei.skill('triage')
    assert_equal 'triage', skill.key
    assert_equal 'Triage', skill.label
    assert_equal 'field_edit', skill.kind
    assert_equal 'code', skill.source
    assert skill.code?
    assert skill.frozen?
  end

  def test_a_duplicate_key_is_refused
    register('triage')

    error = assert_raises(RedmineSensei::SkillRegistry::InvalidSkill) { register('triage') }
    assert_includes error.message, 'already registered'
  end

  def test_an_empty_key_is_refused
    assert_raises(RedmineSensei::SkillRegistry::InvalidSkill) { register('  ') }
  end

  def test_an_unknown_kind_is_refused
    error = assert_raises(RedmineSensei::SkillRegistry::InvalidSkill) do
      register('triage', :kind => 'poetry')
    end
    assert_includes error.message, 'kind'
  end

  def test_an_unknown_tool_fails_at_registration
    error = assert_raises(RedmineSensei::Tools::UnknownTool) do
      register('triage', :tools => %w[search_issues])
    end
    assert_includes error.message, 'search_issues'
  end

  def test_a_tool_that_exists_is_accepted
    RedmineSensei::Tools.register('search_issues', :description => 'Search',
                                                 :handler => ->(_context, _args) { '[]' })
    register('triage', :tools => %w[search_issues])

    assert_equal %w[search_issues], RedmineSensei.skill('triage').tools
  end

  def test_reset_clears_skills_and_tools
    RedmineSensei::Tools.register('search_issues', :description => 'Search',
                                                 :handler => ->(_context, _args) { '[]' })
    register('triage', :tools => %w[search_issues])

    RedmineSensei.reset_skills!

    assert_empty RedmineSensei.registered_skills
    assert_empty RedmineSensei::Tools.names
    refute RedmineSensei.skill?('triage')
  end

  def test_a_database_skill_appears_in_the_merged_list
    SenseiSkill.create!(:key => 'db_skill', :label => 'DB skill', :kind => 'note',
                        :instruction => 'Write a note', :enabled => true)

    skill = RedmineSensei.skill('db_skill')
    assert_equal 'database', skill.source
    assert skill.database?
    assert_includes RedmineSensei::SkillRegistry.names, 'db_skill'
  end

  def test_a_code_skill_wins_over_a_database_skill_with_the_same_key
    register('clash', :description => 'from code')
    SenseiSkill.new(:key => 'clash', :label => 'From DB', :kind => 'note').tap do |record|
      assert record.invalid?, 'a database skill must not shadow a code skill'
      assert_includes record.errors[:key].join, 'already provided'
    end
  end

  def test_a_disabled_database_skill_is_not_listed
    SenseiSkill.create!(:key => 'off_skill', :label => 'Off', :kind => 'note', :enabled => false)

    refute RedmineSensei.skill?('off_skill')
  end

  def test_fetching_an_unknown_skill_raises
    assert_raises(RedmineSensei::SkillRegistry::InvalidSkill) { RedmineSensei.skill('nope') }
  end
end
