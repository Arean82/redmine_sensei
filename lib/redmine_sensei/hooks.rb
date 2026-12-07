# frozen_string_literal: true

module RedmineSensei
  # Two jobs: put the pending proposals for an issue at the bottom of the issue
  # page, where a reviewer already is, and load the plugin's stylesheet and
  # behaviour layer only on the pages that use them.
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_issues_show_details_bottom,
              :partial => 'sensei_proposals/issue_proposals'

    # Loading the assets on every Redmine page would cost every user two
    # requests for a UI they are not looking at, so the hook decides first.
    def view_layouts_base_html_head(context = {})
      return '' unless assets_needed?(context[:controller])

      [
        stylesheet_link_tag('redmine_sensei', :plugin => 'redmine_sensei'),
        javascript_include_tag('redmine_sensei', :plugin => 'redmine_sensei')
      ].join("\n").html_safe
    end

    private

    # The mode is checked here, not only in the menus: an installation that
    # switches from AI-first back to Default must stop shipping the assistant
    # asset, not merely stop showing the assistant.
    def assets_needed?(controller)
      sensei_page?(controller) || RedmineSensei.global_surface?
    end

    def sensei_page?(controller)
      return false unless controller

      name = controller.controller_name.to_s
      return true if name.start_with?('sensei')
      return true if name == 'issues' && controller.action_name.to_s == 'show'

      name == 'settings' && controller.params[:id].to_s == 'redmine_sensei'
    end
  end
end
