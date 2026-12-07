# frozen_string_literal: true

# The project-scoped Ask panel: question in, cited answer out. Read-oriented by
# design — a change the model suggests becomes a pending proposal, never a write.
class SenseiChatController < ApplicationController
  # Streaming needs to write to the socket while the provider is still answering.
  include ActionController::Live

  accept_api_auth :show, :create, :stream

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

  # Server-sent events: `delta` with the answer text as it is written, then one
  # `done` with the stored answer, its citations and any proposal. `error` ends the
  # stream instead of `done`; it is a message on a 200 stream, because the status
  # line was already sent by the time the provider could fail.
  def stream
    prepare_sse

    chat = SenseiChat.for(@project, User.current)
    service = RedmineSensei::ChatService.new(chat, :project => @project, :user => User.current)
    reply = service.ask_streaming(params[:question]) do |delta|
      write_sse('delta', :delta => delta)
    end

    if reply.error
      write_sse('error', :error => reply.error)
    else
      write_sse('done', :answer => reply.answer, :citations => reply.citations,
                        :proposal_id => reply.proposal&.id)
    end
  rescue ActionController::Live::ClientDisconnected
    # The tab was closed mid-answer; nothing is left to send and the exchange is
    # simply dropped, exactly as a cancelled form post would be.
    nil
  rescue StandardError => e
    Rails.logger.warn("redmine_sensei: chat stream failed: #{e.class}: #{e.message}")
    write_sse('error', :error => l(:label_sensei_chat_stream_failed))
  ensure
    response.stream.close unless response.stream.closed?
  end

  private

  def prepare_sse
    response.headers['Content-Type'] = 'text/event-stream'
    response.headers['Cache-Control'] = 'no-cache'
    # Without this nginx buffers the whole body and streaming becomes a slower
    # version of a normal request.
    response.headers['X-Accel-Buffering'] = 'no'
  end

  def write_sse(event, payload)
    response.stream.write("event: #{event}\ndata: #{payload.to_json}\n\n")
  rescue IOError, Errno::EPIPE
    # The browser closed the tab; there is nobody left to tell.
  end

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
