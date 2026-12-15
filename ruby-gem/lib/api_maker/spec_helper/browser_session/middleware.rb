class ApiMaker::SpecHelper::BrowserSession::Middleware
  ROTATE_HEADER = "X-Api-Maker-Spec-Rotate-Session".freeze

  def initialize(app)
    raise "API Maker browser session middleware is test-only" unless Rails.env.test?

    @session_access = RackSessionAccess::Middleware.new(app)
  end

  def call(env)
    response = @session_access.call(env)
    request = ActionDispatch::Request.new(env)

    if request.put? && request.path_info == RackSessionAccess.path && request.headers[ROTATE_HEADER] == "true" && response.first == 302
      # Match Warden's session rotation so API Maker can suppress late cookies
      # issued by responses still using the previous session ID.
      request.session_options[:renew] = true
    end

    response
  end
end
