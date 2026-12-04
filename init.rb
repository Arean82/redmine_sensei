# frozen_string_literal: true

require 'redmine'

Redmine::Plugin.register :redmine_sensei do
  name 'Redmine Sensei'
  author 'Arean Narrayan'
  description 'Auditable AI automation for Redmine. A language model proposes issue changes, a ' \
              'deterministic policy filters them, a human approves, and every applied change keeps ' \
              'its before/after values so it can be reverted.'
  version RedmineSensei::VERSION
  url 'https://github.com/Arean82/redmine_sensei'
  author_url 'https://github.com/Arean82'

  requires_redmine version_or_higher: '6.0.0'

  # The same defaults are merged into whatever Redmine returns, so a setting
  # added in a later version is never nil for an existing installation.
  settings default: RedmineSensei::DEFAULT_SETTINGS,
           partial: 'settings/redmine_sensei_settings'

  project_module :sensei do
    permission :view_sensei_proposals, {
      sensei_proposals: [:index, :show]
    }, read: true
    permission :review_sensei_proposals, {
      sensei_proposals: [:approve, :reject, :revert]
    }
    permission :run_sensei_analysis, {
      sensei_analysis: [:create]
    }
  end

  menu :admin_menu, :sensei_rules,
       { controller: 'sensei_rules', action: 'index' },
       caption: :label_sensei_rules,
       html: { class: 'icon' },
       plugin: :redmine_sensei

  menu :project_menu, :sensei_proposals,
       { controller: 'sensei_proposals', action: 'index' },
       caption: :label_sensei_proposals,
       after: :issues,
       param: :project_id,
       plugin: :redmine_sensei
end

# Patch the issue model once. init.rb is re-run by Redmine's to_prepare block on
# every reload in development, so every patch must be idempotent.
Issue.include(RedmineSensei::IssuePatch) unless Issue.include?(RedmineSensei::IssuePatch)

# The issue page partial is rendered by IssuesController, whose view context does
# not include this plugin's helper. Without this the hook raises on its first call.
# Naming the constant also makes Zeitwerk load the listener at boot, which is what
# registers it on Redmine's view hook in environments without eager loading.
unless IssuesController._helpers.include?(SenseiProposalsHelper)
  IssuesController.helper(SenseiProposalsHelper)
end
RedmineSensei::Hooks
