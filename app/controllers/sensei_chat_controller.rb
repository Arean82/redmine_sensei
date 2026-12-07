# frozen_string_literal: true

# The project-scoped Ask panel: question in, cited answer out. Read-oriented by
# design — a change the model suggests becomes a pending proposal, never a write.
class SenseiChatController < ApplicationController
  accept_api_auth :show, :create

  before_action :find_project_by_project_id
  before_action :authorize_view
  before_action :require_ai_first

  def show
    @chat = SenseiChat.for(@project, User.current)
    @messages = @chat.messages.to_a

    respond_to do |format|
      format.html
      format.json do
        render :json => { :messages => @messages.map { |message| message_json(message) } }
      end
    end
  end

  def create
    @chat = SenseiChat.for(@project, User.current)
    reply = service.ask(params[:question])

    respond_to do |format|
      format.html do
        if reply.error
          flash.now[:error] = reply.error
          @messages = @chat.messages.to_a
          render :action => 'show'
        else
          redirect_to project_sensei_chat_path(@project)
        end
      end
      format.json do
        if reply.error
          render :json => { :error => reply.error }, :status => :unprocessable_entity
        else
          render :json => {
            :answer => reply.answer,
            :citations => reply.citations,
            :proposal_id => reply.proposal&.id
          }
        end
      end
      format.any { head :not_acceptable }
    end
  end

  private

  def service
    RedmineSensei::ChatService.new(@chat, :project => @project, :user => User.current)
  end

  def message_json(message)
    { :id => message.id, :role => message.role, :content => message.content,
      :citations => message.citations, :proposal_id => message.proposal_id,
      :created_at => message.created_at }
  end

  # Talking to the assistant is its own capability, declared as use_sensei_chat
  # with these two actions. Being allowed to read proposals is not enough.
  def authorize_view
    render_403 unless User.current.allowed_to?(:use_sensei_chat, @project)
  end

  # The panel belongs to AI-first. In Default the route exists but refuses, so a
  # bookmark cannot reach a surface the mode does not expose.
  def require_ai_first
    return if RedmineSensei.ai_first?

    render_403
  end
end
