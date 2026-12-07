# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)
require 'tmpdir'
require 'yaml'

class SenseiLocaleReportTest < ActiveSupport::TestCase
  def with_dir(files)
    Dir.mktmpdir do |dir|
      files.each do |name, content|
        File.write(File.join(dir, name), content.to_yaml)
      end
      yield RedmineSensei::LocaleReport.new(:locale_dir => dir)
    end
  end

  def test_lists_only_the_plugin_keys
    with_dir('en.yml' => { 'en' => { 'sensei' => { 'field' => { 'subject' => 'Subject' } },
                                     'label_sensei_rules' => 'Rules' } }) do |report|
      assert_equal %w[label_sensei_rules sensei.field.subject], report.keys
    end
  end

  def test_reports_missing_keys_for_a_locale
    en = { 'en' => { 'sensei' => { 'field' => { 'subject' => 'Subject',
                                                'description' => 'Description' } } } }
    de = { 'de' => { 'sensei' => { 'field' => { 'subject' => 'Betreff' } } } }

    with_dir('en.yml' => en, 'de.yml' => de) do |report|
      assert_equal ['sensei.field.description'], report.missing('de')
      assert_not report.complete?('de')
    end
  end

  def test_treats_a_fully_translated_locale_as_complete
    en = { 'en' => { 'sensei' => { 'field' => { 'subject' => 'Subject' } } } }
    fr = { 'fr' => { 'sensei' => { 'field' => { 'subject' => 'Sujet' } } } }

    with_dir('en.yml' => en, 'fr.yml' => fr) do |report|
      assert_empty report.missing('fr')
      assert report.complete?('fr')
    end
  end

  def test_lists_locale_files_without_en
    en = { 'en' => { 'a' => 'A' } }

    with_dir('en.yml' => en, 'de.yml' => { 'de' => {} }, 'ja.yml' => { 'ja' => {} }) do |report|
      assert_equal %w[de ja], report.locales_with_files
    end
  end

  def test_the_shipped_english_file_is_internally_consistent
    report = RedmineSensei::LocaleReport.new

    assert report.keys.any?
    assert_empty report.missing('en')
  end
end
