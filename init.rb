# frozen_string_literal: true

require 'redmine'

# Skills and tools are registered by this plugin and by others. Redmine re-runs
# initializers on every development reload, so the registry starts empty and is
# rebuilt by whichever plugin registers again.
RedmineSensei.reset_skills!
RedmineSensei.reset_protocols!
RedmineSensei::BuiltinTools.register_all!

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
    # Reports read the project's own numbers and then ask the model to summarise
    # them, so they get a permission of their own: a project can allow automation
    # and reports without exposing the conversational panel.
    permission :view_sensei_reports, {
      sensei_reports: [:show]
    }, read: true
    # The Ask panel, its stream and inline completion are the conversational
    # surface. Skill test invocation is deliberately not here: its only entry
    # point is the admin skills screen, it renders that admin layout, and it sends
    # an arbitrary issue's text to the provider, so it stays administrator only.
    permission :use_sensei_chat, {
      sensei_chat: [:show, :create],
      sensei_completions: [:create]
    }
    # A project's own daily ceiling. It gates nothing at runtime — the gate itself
    # is enforced in Budget — it only decides who may edit the numbers.
    permission :manage_sensei_budget, {
      sensei_project_budgets: [:show, :update]
    }
  end

  # Redmine's admin menu draws its glyph from the icon-<name> class, which maps to
  # a symbol in app/assets/images/icons.svg. A bare 'icon' class renders the slot
  # with no picture, which is why these two entries looked unlabelled. 'bulb' and
  # 'package' are both in the sprite and unused by the core entries above.
  menu :admin_menu, :sensei_rules,
       { controller: 'sensei_rules', action: 'index' },
       caption: :label_sensei_rules,
       icon: 'bulb',
       html: { class: 'icon icon-bulb' },
       plugin: :redmine_sensei

  menu :admin_menu, :sensei_mcp_servers,
       { controller: 'sensei_mcp_servers', action: 'index' },
       caption: :label_sensei_mcp_servers,
       icon: 'server-authentication',
       html: { class: 'icon icon-server-authentication' },
       plugin: :redmine_sensei

  menu :admin_menu, :sensei_skills,
       { controller: 'sensei_skills', action: 'index' },
       caption: :label_sensei_skills,
       icon: 'package',
       html: { class: 'icon icon-package' },
       plugin: :redmine_sensei

  # The caption is resolved per request so the entry disappears in Default mode
  # instead of leading to a panel that refuses.
  menu :project_menu, :sensei_chat,
       { controller: 'sensei_chat', action: 'show' },
       if: proc { RedmineSensei.ai_first? },
       caption: :label_sensei_chat,
       after: :sensei_proposals,
       param: :project_id,
       plugin: :redmine_sensei

  menu :project_menu, :sensei_report,
       { controller: 'sensei_reports', action: 'show' },
       if: proc { RedmineSensei.ai_first? },
       caption: :label_sensei_report,
       after: :sensei_chat,
       param: :project_id,
       plugin: :redmine_sensei

  # Not mode-gated: a budget applies in Default mode too, because that is where
  # unattended automation spends the money.
  menu :project_menu, :sensei_budget,
       { controller: 'sensei_project_budgets', action: 'show' },
       caption: :label_sensei_project_budget,
       after: :sensei_report,
       param: :project_id,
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
# Observes the mode change on the generic plugin settings action. Applied at
# runtime from this initializer, so uninstalling the plugin removes it with the
# plugin; Redmine's own file is never edited.
unless SettingsController.include?(RedmineSensei::SettingsPatch)
  SettingsController.prepend(RedmineSensei::SettingsPatch)
end

unless IssuesController._helpers.include?(SenseiProposalsHelper)
  IssuesController.helper(SenseiProposalsHelper)
end
RedmineSensei::Hooks
