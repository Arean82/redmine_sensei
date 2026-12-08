# frozen_string_literal: true

# The per-project daily ceiling. Editing it needs :edit_project, because it
# controls what that project may spend — not a proposal review permission.
class SenseiProjectBudgetsController < ApplicationController
  before_action :find_project_by_project_id
  # Resolved through manage_sensei_budget, declared in init.rb.
  before_action :authorize

  def show
    @budget = SenseiProjectBudget.for(@project) || SenseiProjectBudget.new(:project => @project)
    @usage = usage_counts
  end

  def update
    @budget = SenseiProjectBudget.find_or_initialize_by(:project_id => @project.id)
    @budget.assign_attributes(budget_params)

    if @budget.save
      flash[:notice] = l(:notice_successful_update)
      redirect_to project_sensei_budget_path(@project)
    else
      @usage = usage_counts
      render :show
    end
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
