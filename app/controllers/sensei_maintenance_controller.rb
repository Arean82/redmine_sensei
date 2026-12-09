# frozen_string_literal: true

# Maintenance actions that belong with the settings but cannot be part of the
# settings form itself: Redmine saves plugin settings by replacing the whole hash,
# so retention has to be an explicit, separate action.
class SenseiMaintenanceController < ApplicationController
  accept_api_auth :prune, :triage

  before_action :require_admin

  def prune
    result = RedmineSensei::Pruner.new.call
    remember_prune_time

    flash[:notice] = l(:notice_sensei_pruned,
                       :runs => result.runs,
                       :proposals => result.proposals,
                       :audit_entries => result.audit_entries)
    respond_to do |format|
      format.html { redirect_to plugin_settings_path('redmine_sensei') }
      format.json do
        render :json => {
          :runs => result.runs,
          :proposals => result.proposals,
          :audit_entries => result.audit_entries,
          :last_pruned_at => Setting['plugin_redmine_sensei'].to_h['last_pruned_at']
        }
      end
    end
  end

  # Queues the same sweep cron runs: one job for every scheduled rule.
  def triage
    unless RedmineSensei.enabled?
      flash[:warning] = l(:warning_sensei_disabled)
      return respond_disabled
    end

    RedmineSensei::ScheduledSweepJob.perform_later
    flash[:notice] = l(:notice_sensei_sweep_queued)
    respond_to do |format|
      format.html { redirect_to sensei_rules_path }
      format.json { render :json => { :queued => true } }
    end
  end

  private

  def respond_disabled
    respond_to do |format|
      format.html { redirect_to plugin_settings_path('redmine_sensei') }
      format.json { render :json => { :errors => [l(:warning_sensei_disabled)] }, :status => :unprocessable_entity }
    end
  end

  # Persisted in the settings hash rather than in the cache: "when did we last
  # prune" has to survive a restart to be useful.
  def remember_prune_time
    Setting['plugin_redmine_sensei'] =
      RedmineSensei.stored_settings.merge('last_pruned_at' => Time.current.utc.iso8601)
    Setting.clear_cache
  end
end
