# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)
require 'psych'

# Guards the locale file itself: it must parse, it must not define the same key
# twice, and every literal key the plugin asks for must exist. Static and
# deterministic — no regex, no Rails loading of the views.
class SenseiLocalesTest < ActiveSupport::TestCase
  ROOT = File.expand_path('../..', __dir__)

  def locale_path
    File.join(ROOT, 'config', 'locales', 'en.yml')
  end

  def source_files
    Dir[File.join(ROOT, 'app', '**', '*.rb')] +
      Dir[File.join(ROOT, 'app', '**', '*.erb')] +
      Dir[File.join(ROOT, 'lib', '**', '*.rb')] +
      [File.join(ROOT, 'init.rb')]
  end

  def test_locale_file_parses
    data = YAML.load_file(locale_path)

    assert data.is_a?(Hash), 'en.yml must be a mapping'
    assert data.key?('en'), 'en.yml must be rooted at "en"'
  end

  def test_no_duplicate_keys
    document = Psych.parse_file(locale_path)
    duplicates = []

    walk = lambda do |node, path|
      return unless node.is_a?(Psych::Nodes::Mapping)

      seen = {}
      node.children.each_slice(2) do |key_node, value_node|
        key = key_node.respond_to?(:value) ? key_node.value.to_s : key_node.to_s
        duplicates << (path + [key]).join('.') if seen[key]
        seen[key] = true
        walk.call(value_node, path + [key])
      end
    end

    walk.call(document.root, [])

    assert_empty duplicates, "duplicate locale keys: #{duplicates.join(', ')}"
  end

  # Checks against I18n rather than only this file: reusing a Redmine key such as
  # :field_issue is correct, and redefining it here would be a duplicate.
  def test_every_literal_key_used_in_the_code_exists
    missing = []

    source_files.each do |file|
      File.read(file).each_line do |line|
        literal_keys(line).each do |key|
          # Interpolated keys are covered by the family test below.
          next if key.include?('#{')

          missing << "#{key} (#{short(file)})" unless I18n.exists?(key, :en)
        end
      end
    end

    assert_empty missing.uniq, "keys used but not defined:\n#{missing.uniq.join("\n")}"
  end

  # The keys that are built at runtime. Each one is checked against the concrete
  # values that exist, so a new status or field cannot be added without a label.
  def test_dynamic_key_families_are_complete
    SenseiProposal::STATUSES.each { |status| assert_key "sensei.status.#{status}" }
    SenseiProposal::REJECTION_REASONS.each { |reason| assert_key "sensei.rejection.#{reason}" }
    SenseiRun::STATUSES.each { |status| assert_key "sensei.run_status.#{status}" }
    SenseiRule::EVENTS.each { |event| assert_key "sensei.event.#{event}" }
    RedmineSensei::FIELDS.each { |field| assert_key "sensei.field.#{field}" }
    %w[dropped refused].each { |decision| assert_key "sensei.decision.#{decision}" }
    %w[proposed applied auto_applied auto_apply_failed rejected reverted stale]
      .each { |action| assert_key "sensei.audit.#{action}" }
  end

  private

  def assert_key(key)
    assert I18n.exists?(key, :en), "missing locale key: #{key}"
  end

  def short(file)
    file.sub("#{ROOT}/", '')
  end

  # Scans one line for l(...) and I18n.t(...) calls whose first argument is a
  # literal symbol or string. Interpolated keys are covered by the family test.
  def literal_keys(line)
    keys = []
    ['l(', 'I18n.t('].each do |call|
      start = 0
      while (index = line.index(call, start))
        keys << leading_key(line[(index + call.length)..].to_s) if call_boundary?(line, index)
        start = index + call.length
      end
    end
    keys.compact
  end

  # A call, not the tail of a longer name such as "id_list(".
  def call_boundary?(line, index)
    return true if index.zero?

    before = line[index - 1]
    !(alphanumeric?(before) || before == '_')
  end

  def alphanumeric?(char)
    code = char.ord
    (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
  end

  def leading_key(text)
    rest = text.lstrip
    if rest.start_with?(':')
      read_symbol(rest[1..].to_s)
    elsif rest.start_with?("'", '"')
      quote = rest[0]
      stop = rest.index(quote, 1)
      stop ? rest[1...stop] : nil
    end
  end

  def read_symbol(text)
    name = +''
    text.each_char do |char|
      break unless alphanumeric?(char) || char == '_'

      name << char
    end
    name.empty? ? nil : name
  end
end
