# frozen_string_literal: true

module SenseiProposalsHelper
  # Renders one value of a proposal in human terms. Ids are resolved against the
  # issue's project so a reviewer sees "Alice" instead of 42, and long text is
  # truncated for the list views only.
  def sensei_value(issue, field, value, truncate_text: false)
    @sensei_lookup_cache ||= {}

    if RedmineSensei.custom_field_field?(field)
      return sensei_custom_value(issue, field, value, truncate_text)
    end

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
    when 'category_id'
      return l(:label_sensei_no_category) if value.nil?

      @sensei_lookup_cache[[field, value]] ||= IssueCategory.find_by(:id => value)&.name || "-"

    else
      text = value.to_s
      truncate_text ? truncate(text, :length => 120) : text
    end
  end

  # Resolves a custom field value the way Redmine would render it, falling back
  # to the raw value when the custom field no longer exists.
  def sensei_custom_value(issue, field, value, truncate_text)
    custom_field = RedmineSensei.custom_field_for(field)
    return "-" if custom_field.nil?

    rendered =
      if value.nil? || (value.respond_to?(:empty?) && value.empty?)
        l(:label_sensei_empty_value)
      else
        custom_field.format.formatted_value(self, custom_field, value, issue, false)
      end
    truncate_text ? truncate(strip_tags(rendered.to_s), :length => 120) : rendered
  end

  # The value as it was when the proposal was made, which is what a reviewer
  # needs to compare against; the issue may have changed since.
  def sensei_baseline_value(proposal, field, truncate_text: false)
    stored = proposal.baseline[field]
    return l(:label_sensei_empty_value) if stored.nil? || (stored.respond_to?(:empty?) && stored.empty?)

    sensei_value(proposal.issue, field, stored, truncate_text: truncate_text)
  end

  # A dash when the model did not report a number: absence is not certainty.
  def sensei_confidence_label(proposal)
    value = proposal.min_confidence
    return content_tag(:span, '-', :class => 'sensei-confidence-missing') if value.nil?

    css = 'sensei-confidence'
    css += ' sensei-confidence--low' if value < 50
    css += ' sensei-confidence--medium' if value >= 50 && value < 80
    content_tag(:span, "#{value}%", :class => css,
                :title => l(:label_sensei_confidence_info))
  end

  def sensei_field_label(field)
    RedmineSensei.field_label(field)
  end

  def sensei_changes_table(proposal, truncate_text: false)
    return ''.html_safe if proposal.issue.nil?

    render :partial => 'sensei_proposals/changes',
           :locals => { :proposal => proposal, :truncate_text => truncate_text }
  end
end
