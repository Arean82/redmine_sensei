# frozen_string_literal: true

module RedmineSensei
  # Puts the pending proposals for the issue at the bottom of the issue page,
  # where a reviewer already is. Read-only for users without the review
  # permission: the approve and reject forms are only rendered when allowed.
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_issues_show_details_bottom,
              :partial => 'sensei_proposals/issue_proposals'
  end
end
