class ApiMaker::SessionShadowMiddleware
  def initialize(app)
    @app = app
  end

  def call(env)
    request = ActionDispatch::Request.new(env)

    ApiMaker::SessionShadowStore.load!(request:)

    if ApiMaker::SessionStatusRequest.probe?(env)
      request.session_options[:skip] = true
      return @app.call(env)
    end

    status, headers, response = @app.call(env)

    # Has to run before the session middleware commits, which is after this
    # middleware returns, and after the app so a rotation performed by the app
    # is visible.
    ApiMaker::SessionShadowStore.skip_stale_session_cookie!(request:)
    ApiMaker::SessionShadowStore.persist!(request:)

    [status, headers, response]
  end
end
