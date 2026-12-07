# frozen_string_literal: true

module RedmineSensei
  # The read-only tools shipped with the plugin. Every one of them answers as the
  # rule's author, so a tool can never surface an issue, a comment or a wiki page
  # that the person who configured the rule may not read.
  module BuiltinTools
    MAX_RESULTS = 20

    module_function

    def register_all!
      register_search_issues
      register_read_issue
      register_list_versions
      register_assignable_users
      register_read_wiki_page
      register_find_related
    end

    def register_search_issues
      Tools.register(
        'search_issues',
        :description => 'Search issues in the current project by words in the subject or description. Returns ids and subjects.',
        :parameters => {
          'type' => 'object',
          'properties' => {
            'query' => { 'type' => 'string', 'description' => 'Words to look for' },
            'open_only' => { 'type' => 'boolean', 'description' => 'Only issues still open' }
          },
          'required' => %w[query]
        },
        :handler => lambda { |context, arguments| search_issues(context, arguments) }
      )
    end

    def search_issues(context, arguments)
      query = arguments['query'].to_s.strip
      return '[]' if query.empty?

      scope = Issue.visible(context.identity)
                   .where(:project_id => context.issue.project_id)
                   .where.not(:id => context.issue.id)
      scope = scope.open if arguments['open_only']
      # Bound parameters, escaped with Redmine's own helper: no regex and no
      # interpolation of user or model input into SQL.
      pattern = "%#{Issue.sanitize_sql_like(query)}%"
      scope = scope.where('issues.subject LIKE :pattern OR issues.description LIKE :pattern',
                          :pattern => pattern)

      rows = scope.order(:updated_on => :desc).limit(MAX_RESULTS).pluck(:id, :subject, :status_id)
      rows.map { |id, subject, status_id| { 'id' => id, 'subject' => subject, 'status_id' => status_id } }.to_json
    end

    def register_read_issue
      Tools.register(
        'read_issue',
        :description => 'Read one issue: subject, description, status, priority, assignee, tracker and recent comments.',
        :parameters => {
          'type' => 'object',
          'properties' => { 'id' => { 'type' => 'integer', 'description' => 'Issue id' } },
          'required' => %w[id]
        },
        :handler => lambda { |context, arguments| read_issue(context, arguments) }
      )
    end

    def read_issue(context, arguments)
      issue = Issue.visible(context.identity).find_by(:id => arguments['id'].to_i)
      return { 'error' => 'not found or not visible' }.to_json if issue.nil?

      {
        'id' => issue.id,
        'subject' => issue.subject,
        'description' => issue.description.to_s,
        'status' => issue.status&.name,
        'priority' => issue.priority&.name,
        'tracker' => issue.tracker&.name,
        'assignee' => issue.assigned_to&.name,
        'comments' => issue.journals.visible(context.identity)
                          .where.not(:notes => [nil, '']).order(:id => :desc)
                          .limit(5).pluck(:notes).reverse
      }.to_json
    end

    def register_list_versions
      Tools.register(
        'list_versions',
        :description => 'List the versions of the current project with their status and due date.',
        :parameters => { 'type' => 'object', 'properties' => {} },
        :handler => lambda { |context, _arguments| list_versions(context) }
      )
    end

    def list_versions(context)
      project = context.issue.project
      return '[]' if project.nil?

      project.versions.order(:effective_date => :desc).limit(MAX_RESULTS).map do |version|
        { 'id' => version.id, 'name' => version.name, 'status' => version.status,
          'due_date' => version.effective_date&.to_s }
      end.to_json
    end

    def register_assignable_users
      Tools.register(
        'assignable_users',
        :description => 'List the principals that may be assigned to this issue, with their ids.',
        :parameters => { 'type' => 'object', 'properties' => {} },
        :handler => lambda { |context, _arguments| assignable_users(context) }
      )
    end

    def assignable_users(context)
      issue = context.issue
      return '[]' if issue.project.nil?

      issue.project.assignable_users(issue.tracker).limit(MAX_RESULTS).map do |principal|
        { 'id' => principal.id, 'name' => principal.name,
          'group' => principal.is_a?(Group) }
      end.to_json
    end

    def register_read_wiki_page
      Tools.register(
        'read_wiki_page',
        :description => 'Read a wiki page of the current project by its title.',
        :parameters => {
          'type' => 'object',
          'properties' => { 'title' => { 'type' => 'string' } },
          'required' => %w[title]
        },
        :handler => lambda { |context, arguments| read_wiki_page(context, arguments) }
      )
    end

    def read_wiki_page(context, arguments)
      project = context.issue.project
      return { 'error' => 'no project' }.to_json if project.nil?
      return { 'error' => 'wiki disabled' }.to_json unless project.module_enabled?(:wiki)

      page = project.wiki&.find_page(arguments['title'].to_s, :with_redirect => false)
      return { 'error' => 'page not found' }.to_json if page.nil?

      { 'title' => page.title, 'content' => page.content&.text.to_s }.to_json
    end

    def register_find_related
      Tools.register(
        'find_related',
        :description => 'Find issues in this project whose subject and description are close to this one. Useful for duplicate detection.',
        :parameters => {
          'type' => 'object',
          'properties' => {
            'limit' => { 'type' => 'integer', 'description' => 'How many to return, at most 20' }
          }
        },
        :handler => lambda { |context, arguments| find_related(context, arguments) }
      )
    end

    def find_related(context, arguments)
      limit = arguments['limit'].to_i
      limit = RedmineSensei.similarity_examples if limit <= 0
      limit = MAX_RESULTS if limit > MAX_RESULTS

      Embedder.new.neighbours(context.issue, context.identity, :limit => limit).map do |neighbour|
        { 'id' => neighbour.issue_id, 'subject' => neighbour.subject, 'score' => neighbour.score }
      end.to_json
    end
  end
end
