class ApiMaker::Configuration
  REQUEST_CONCURRENCY_MODES = [:auto, :mutex, :multi_connection, :none].freeze
  DEFAULT_COMMAND_TIMEOUT = 60

  attr_accessor(
    :ability_class_name,
    :before_create_event_callbacks,
    :command_timeout,
    :devise_sign_in_enabled,
    :devise_sign_out_enabled,
    :on_invalid_search_term,
    :on_thread_callbacks,
    :postgres_jit_off_models,
    :profiling,
    :react_native_path,
    :renew_session_on_status,
    :request_concurrency_mode,
    :threadding
  )

  def self.current
    @current ||= ApiMaker::Configuration.new
  end

  def self.configure
    yield ApiMaker::Configuration.current
  end

  def self.profile(name_block, &)
    if ApiMaker::Configuration.current.profiling
      Rack::MiniProfiler.step("AM #{name_block.call}", &)
    else
      yield
    end
  end

  def initialize
    self.ability_class_name = "ApiMaker::Ability"
    self.before_create_event_callbacks = []
    self.command_timeout = DEFAULT_COMMAND_TIMEOUT
    self.devise_sign_in_enabled = true
    self.devise_sign_out_enabled = true
    self.postgres_jit_off_models = []
    self.renew_session_on_status = true
    self.request_concurrency_mode = :auto
    self.threadding = true

    @on_error = []
    @on_test_error_log = []
  end

  def ability_class
    ability_class_name.constantize
  end

  def before_create_event(&blk)
    before_create_event_callbacks << blk
  end

  def on_test_error_log(&blk)
    @on_test_error_log << blk
  end

  def on_error(&blk)
    @on_error << blk
  end

  def on_thread(&blk)
    @on_thread_callbacks ||= []
    @on_thread_callbacks << blk
  end

  def report_error(command: nil, controller: nil, error:, response: nil)
    @on_error.each do |on_error|
      on_error.call(command:, controller:, error:, response:)
    end
  end
end
