# frozen_string_literal: true

module SenseiProposalsHelper
  # Renders one value of a proposal in human terms. Ids are resolved against the
  # issue's project so a reviewer sees "Alice" instead of 42, and long text is
  # truncated for the list views only.
  def sensei_value(issue, field, value, truncate_text: false)
    @sensei_lookup_cache ||= {}
    case field
    when 'priority_id'
      @sensei_lookup_cache[[field, value]] ||= IssuePriority.find_by(:id => value)&.name || "-"
    when 'assigned_to_id'
      return l(:label_sensei_unassigned) if value.nil?

      @sensei_lookup_cache[[field, value]] ||= Principal.find_by(:id => value)&.name || "-"
    when 'tracker_id'
      @sensei_lookup_cache[[field, value]] ||= Tracker.find_by(:id => value)&.name || "-"
    when 'status_id'
      @sensei_lookup_cache[[field, value]] ||= IssueStatus.find_by(:id => value)&.name || "-"
    else
      text = value.to_s
      truncate_text ? truncate(text, :length => 120) : text
    end
  end

  def sensei_changes_table(proposal, truncate_text: false)
    return ''.html_safe if proposal.issue.nil?

    render :partial => 'sensei_proposals/changes',
           :locals => { :proposal => proposal, :truncate_text => truncate_text }
  end
end
