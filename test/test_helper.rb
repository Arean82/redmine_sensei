# frozen_string_literal: true

# Redmine's own test helper. Resolved from the process working directory, which
# the Rails test runner sets to the Redmine root, because the plugin is not
# necessarily installed under <root>/plugins during development.
redmine_root = Dir.pwd
test_helper = File.join(redmine_root, 'test', 'test_helper.rb')
unless File.file?(test_helper)
  raise "cannot find Redmine's test_helper under #{redmine_root}"
end

require test_helper
