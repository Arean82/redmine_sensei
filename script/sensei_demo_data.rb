# frozen_string_literal: true

# Demo data for screenshots, and the matching removal.
#
# Everything it creates is marked: the project identifier, the rule name, the
# issue subjects and the MCP server names all carry the same token, so `remove`
# can delete exactly what `add` created and nothing else. It never touches usage
# counters, audit rows of real proposals, the plugin settings, or any other
# project.
#
#   bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb add
#   bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb remove

TOKEN = 'sensei-demo'
PROJECT_IDENTIFIER = TOKEN
PROJECT_NAME = 'Sensei demo'
RULE_NAME = 'Sensei demo triage'
SUBJECT_PREFIX = "[#{TOKEN}] "
DEMO_ROLE_NAME = 'Sensei demo'
MCP_NAME_PREFIX = "#{TOKEN}-"

def remove!
  project = Project.find_by(:identifier => PROJECT_IDENTIFIER)
  rule = SenseiRule.find_by(:name => RULE_NAME)
  issue_ids = Issue.where('subject LIKE ?', "#{SUBJECT_PREFIX}%").pluck(:id)

  SenseiMcpServer.where('name LIKE ?', "#{MCP_NAME_PREFIX}%").delete_all

  SenseiProposal.where(:issue_id => issue_ids).delete_all if issue_ids.any?
  SenseiProposal.where(:rule_id => rule.id).delete_all if rule
  SenseiRun.where(:issue_id => issue_ids).delete_all if issue_ids.any?
  SenseiRun.where(:rule_id => rule.id).delete_all if rule

  Issue.where(:id => issue_ids).each(&:destroy)
  rule&.destroy
  project&.destroy
  Role.find_by(:name => DEMO_ROLE_NAME, :builtin => 0)&.destroy
  puts "removed demo data (issues=#{issue_ids.size})"
end

def add!
  remove!

  project = Project.create!(:name => PROJECT_NAME, :identifier => PROJECT_IDENTIFIER,
                            :description => 'Sample project used for the plugin screenshots.',
                            :is_public => true)
  project.enabled_module_names = (project.enabled_module_names + %w[sensei issue_tracking wiki]).uniq
  project.save!
  project.trackers << Tracker.first unless project.trackers.any?

  author = User.find_by(:login => 'admin') || User.first
  # The pages under test are project pages, so the account taking the screenshots
  # has to be a member of this project under a role that carries the plugin's own
  # permissions. A dedicated demo role is used rather than editing a real one.
  role = Role.find_or_initialize_by(:name => DEMO_ROLE_NAME)
  if role.new_record?
    role.assign_attributes(:builtin => 0, :issues_visibility => 'default',
                           :users_visibility => 'members_of_visible_projects')
    role.permissions = %i[view_issues add_issues edit_issues
                          view_sensei_proposals review_sensei_proposals
                          run_sensei_analysis view_sensei_reports use_sensei_chat]
    role.save!
  end
  Member.create!(:project => project, :user => author, :roles => [role]) unless
    project.members.exists?(:user_id => author.id)
  status = IssueStatus.first
  priority = IssuePriority.where(:is_default => true).first || IssuePriority.first
  tracker = project.trackers.first

  issues = [
    { :subject => "#{SUBJECT_PREFIX}Checkout fails for gift cards",
      :description => 'Paying with a gift card returns a 500 error. Reproduced twice, both on staging.' },
    { :subject => "#{SUBJECT_PREFIX}Report export times out",
      :description => 'The monthly report export never finishes; the request dies after 60 seconds.' },
    { :subject => "#{SUBJECT_PREFIX}Add CSV import for contacts",
      :description => 'Support imports contacts by hand every week. A CSV upload would remove that work.' }
  ].map do |attributes|
    Issue.create!(attributes.merge(:project => project, :tracker => tracker, :author => author,
                                   :status => status, :priority => priority))
  end

  rule = SenseiRule.create!(:name => RULE_NAME, :project_id => project.id,
                            :trigger_event => 'issue_created', :enabled => true,
                            :allowed_fields => %w[priority_id description],
                            :instruction => 'Raise priority when the report shows a production failure, and rewrite the description so it states what broke and how it was reproduced.',
                            :author_id => author.id)

  proposal = SenseiProposal.create!(
    :rule_id => rule.id, :issue_id => issues.first.id, :project_id => project.id,
    :status => 'pending', :model => 'demo-model', :prompt_tokens => 812, :completion_tokens => 96,
    :rationale => 'The report names a 500 on checkout, which is a production failure, so the priority rises and the description is rewritten to lead with the symptom.',
    :changes => { 'priority_id' => priority.id == 2 ? 3 : 2,
                  'description' => "Checkout returns a 500 when a gift card is applied.\n\nSteps: add a gift card, submit the order, the server answers 500. Reproduced twice on staging." },
    :baseline => { 'priority_id' => priority.id,
                   'description' => issues.first.description }
  )

  SenseiRun.create!(:rule_id => rule.id, :issue_id => issues.first.id, :status => 'succeeded',
                    :model => 'demo-model', :prompt_tokens => 812, :completion_tokens => 96,
                    :latency_ms => 1840, :created_at => Time.current - 12.minutes)
  SenseiRun.create!(:rule_id => rule.id, :issue_id => issues.second.id, :status => 'succeeded',
                    :model => 'demo-model', :prompt_tokens => 640, :completion_tokens => 48,
                    :latency_ms => 1210, :created_at => Time.current - 4.minutes)
  SenseiRun.create!(:rule_id => rule.id, :issue_id => issues.third.id, :status => 'skipped',
                    :model => 'demo-model', :created_at => Time.current - 2.minutes,
                    :error_message => 'pending proposal limit reached for this issue')

  # Two external MCP servers, so the MCP tab and the servers page show a real
  # list rather than an empty table. They are disabled: a screenshot must not
  # make the instance try to reach a host that does not exist, and discovery is
  # lazy, so an enabled fake would only log a connection error on first use.
  mcp_servers = [
    { :name => "#{MCP_NAME_PREFIX}issues", :transport => 'http',
      :url => 'https://mcp.example.com/issues', :prefix => 'issues__',
      :instructions => 'Look up and read issues by id or by query.' },
    { :name => "#{MCP_NAME_PREFIX}wiki", :transport => 'http',
      :url => 'https://mcp.example.com/wiki', :prefix => 'wiki__',
      :instructions => 'Search and read wiki pages of the current project.' }
  ].map do |attributes|
    SenseiMcpServer.create!(attributes.merge(:enabled => false, :cache_minutes => 10, :timeout => 5,
                                             :read_only => true))
  end

  puts format('created project %s, %d issues, rule %d, proposal %d, 3 runs, %d MCP servers',
              project.identifier, issues.size, rule.id, proposal.id, mcp_servers.size)
end

case ARGV.first.to_s
when 'add' then add!
when 'remove' then remove!
else
  warn 'usage: sensei_demo_data.rb add|remove'
  exit 1
end
