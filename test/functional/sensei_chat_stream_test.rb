# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The stream is a real HTTP contract — headers, framing, and what arrives before
# the reply is finished — so it is exercised through the whole stack rather than
# by calling the action directly. ActionController::Live writes to the response
# stream in its own thread, which a controller unit test cannot observe.
class SenseiChatStreamTest < Redmine::IntegrationTest
  def setup
    super
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @previous_settings = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = @previous_settings.to_h.merge(
      'enabled' => '1', 'mode' => 'ai_first', 'endpoint' => 'https://api.example.com/v1',
      'api_key' => 'k', 'model' => 'm', 'embedding_model' => 'embed-test'
    )
    Setting.clear_cache
    SenseiChat.delete_all
    SenseiChatMessage.delete_all
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous_settings || {}
    Setting.clear_cache
    SenseiChat.delete_all
    SenseiChatMessage.delete_all
    super
  end

  # Stands in for ChatService: yields two deltas, then reports the finished reply.
  class FakeService
    def initialize(answer, error = nil)
      @answer = answer
      @error = error
    end

    def ask_streaming(_question, &block)
      return RedmineSensei::ChatService::Reply.new(:answer => nil, :error => @error) if @error

      block.call(@answer[0, 8]) if block
      block.call(@answer[8..].to_s) if block
      RedmineSensei::ChatService::Reply.new(:answer => @answer, :citations => [],
                                            :proposal => nil, :error => nil)
    end
  end

  def stub_service(service)
    RedmineSensei::ChatService.stubs(:new).returns(service)
  end

  def post_stream(question = 'why is #1 blocked')
    post "/projects/#{@project.identifier}/sensei_chat/stream", :params => { :question => question }
  end

  def test_the_stream_sends_deltas_then_done
    log_user('admin', 'admin')
    stub_service(FakeService.new('Because #1 is open.'))

    post_stream

    assert_response :success
    assert_equal 'text/event-stream', response.headers['Content-Type']
    assert_equal 'no', response.headers['X-Accel-Buffering'],
                 'without this nginx buffers the body and nothing streams'
    assert_equal 2, body.scan('event: delta').length
    assert_equal 1, body.scan('event: done').length
    assert_includes body, 'Because #1 is open.'
  end

  def test_the_stream_reports_an_error_as_an_event
    log_user('admin', 'admin')
    stub_service(FakeService.new(nil, 'daily question limit reached'))

    post_stream

    assert_response :success, 'the status line is already sent by the time a call can fail'
    assert_includes body, 'event: error'
    assert_includes body, 'daily question limit reached'
    refute_includes body, 'event: done'
  end

  def test_the_stream_is_refused_in_default_mode
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge('mode' => 'default')
    Setting.clear_cache
    log_user('admin', 'admin')
    stub_service(FakeService.new('never reached'))

    post_stream

    assert_response :forbidden
    refute_includes body, 'event: delta'
  end

  def test_the_stream_requires_the_chat_permission
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge('mode' => 'ai_first')
    Setting.clear_cache
    log_user('jsmith', 'jsmith')
    stub_service(FakeService.new('never reached'))

    post_stream

    assert_response :forbidden
  end
end
