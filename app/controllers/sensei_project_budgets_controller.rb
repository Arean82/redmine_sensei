# frozen_string_literal: true

# The per-project daily ceiling. Editing it needs :edit_project, because it
# controls what that project may spend — not a proposal review permission.
class SenseiProjectBudgetsController < ApplicationController
  accept_api_auth :show, :update

  before_action :find_project_by_project_id
  # Resolved through manage_sensei_budget, declared in init.rb.
  before_action :authorize

  def show
    @budget = SenseiProjectBudget.for(@project) || SenseiProjectBudget.new(:project => @project)
    @usage = usage_counts

    respond_to do |format|
      format.html
      format.json { render :json => budget_json }
    end
  end

  def update
    @budget = SenseiProjectBudget.find_or_initialize_by(:project_id => @project.id)
    @budget.assign_attributes(budget_params)

    if @budget.save
      flash[:notice] = l(:notice_successful_update)
      respond_to do |format|
        format.html { redirect_to project_sensei_budget_path(@project) }
        format.json { render :json => budget_json }
      end
    else
      @usage = usage_counts
      respond_to do |format|
        format.html { render :show }
        format.json { render :json => { :errors => @budget.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def budget_json
    {
      :project_id => @project.id,
      :project => { :id => @project.id, :identifier => @project.identifier, :name => @project.name },
      :daily_call_limit => @budget.daily_call_limit,
      :daily_token_limit => @budget.daily_token_limit,
      :usage => @usage
    }
  end

  private

  def budget_params
    params.require(:sensei_project_budget)
          .permit(:daily_call_limit, :daily_token_limit)
  end

  # Today's spend for the project, from the same rows the budget counts, so the
  # page cannot disagree with the gate.
  def usage_counts
    scope = SenseiRun.where(:created_at => Time.current.beginning_of_day..Time.current.end_of_day)
                     .where(:status => RedmineSensei::Budget::COUNTED_STATUSES)
                     .where(:project_id => @project.id)
    { :calls => scope.count,
      :tokens => scope.sum('COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)').to_i }
  end
end
