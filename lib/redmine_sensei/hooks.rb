# frozen_string_literal: true

module RedmineSensei
  # Two jobs: put the pending proposals for an issue at the bottom of the issue
  # page, where a reviewer already is, and load the plugin's stylesheet and
  # behaviour layer only on the pages that use them.
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_issues_show_details_bottom,
              :partial => 'sensei_proposals/issue_proposals'
    # Form-scoped, not body_bottom: the completion script belongs inside the issue
    # form, and view_layouts_base_body_bottom is redmine_ai_assistant's hook — two
    # plugins on it means two widgets in the same corner. The wiki editor has no
    # form hook in this Redmine (view_wiki_form_bottom is registered by other
    # plugins but never called), so the wiki script is emitted from the head hook
    # below, scoped to the edit action.
    render_on :view_issues_form_details_bottom,
              :partial => 'sensei_completions/ghost_text'

    # Loading the assets on every Redmine page would cost every user two
    # requests for a UI they are not looking at, so the hook decides first.
    def view_layouts_base_html_head(context = {})
      return '' unless assets_needed?(context[:controller])

      parts = [
        stylesheet_link_tag('redmine_sensei', :plugin => 'redmine_sensei'),
        javascript_include_tag('redmine_sensei', :plugin => 'redmine_sensei')
      ]
      parts << wiki_completion_script(context[:controller])
      parts.compact.join("\n").html_safe
    end

    private

    # The wiki editor is the one completion target with no form hook, so its script
    # is emitted here, only on action=edit of a real wiki controller. Rendering it
    # through the head hook keeps it off every other page, which is what the
    # body_bottom mount got wrong.
    def wiki_completion_script(controller)
      return nil unless controller
      return nil unless controller.controller_name.to_s == 'wiki'
      return nil unless controller.action_name.to_s == 'edit'
      return nil unless RedmineSensei.enabled? && RedmineSensei.ai_first?

      project = controller.instance_variable_get(:@project)
      return nil if project.nil?

      controller.render_to_string(:partial => 'sensei_completions/wiki_ghost_text',
                                 :locals => { :project => project })
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: could not render the wiki completion script: #{e.class}: #{e.message}")
      nil
    end

    # The mode is checked here, not only in the menus: an installation that
    # switches from AI-first back to Default must stop shipping the assistant
    # asset, not merely stop showing the assistant.
    def assets_needed?(controller)
      sensei_page?(controller) || wiki_edit?(controller) || RedmineSensei.global_surface?
    end

    def wiki_edit?(controller)
      return false unless controller

      controller.controller_name.to_s == 'wiki' && controller.action_name.to_s == 'edit'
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
