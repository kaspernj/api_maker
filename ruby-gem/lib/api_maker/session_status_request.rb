class ApiMaker::SessionStatusRequest
  PATH = "/api_maker/session_statuses".freeze

  def self.probe?(env)
    %w[GET HEAD].include?(env["REQUEST_METHOD"]) && status_path?(env)
  end

  # Host middleware that authenticates before routing can use this in place of
  # Warden#authenticate. Ordinary requests still use Warden's normal flow.
  def self.authenticate(request, scope:)
    env = request.env
    return probe_user(request, scope:) if probe?(env)

    warden = env.fetch("warden")
    return warden.authenticate(scope:) unless nonrenewing_refresh?(env)

    env["devise.skip_trackable"] = true
    result = catch(:warden) { warden.authenticate(scope:) }
    result unless result.is_a?(Hash)
  end

  def self.probe_user(request, scope:)
    warden = request.env.fetch("warden")
    user = warden.session_serializer.fetch(scope)
    return remembered_user(warden, scope) unless user
    return unless user.active_for_authentication?
    return user unless user.respond_to?(:timedout?) && user.timedout?(last_request_at(request, scope))

    user if Devise::Hooks::Proxy.new(warden).remember_me_is_active?(user)
  end

  def self.last_request_at(request, scope)
    value = request.session["warden.user.#{scope}.session"]&.fetch("last_request_at", nil)

    case value
    when Integer then Time.zone.at(value)
    when String then Time.zone.parse(value)
    else value
    end
  end

  def self.remembered_user(warden, scope)
    model = Devise.mappings.fetch(scope).to
    return unless model.respond_to?(:serialize_from_cookie)

    key = model.rememberable_options.fetch(:key, "remember_#{scope}_token")
    cookie = warden.cookies.signed[key]
    return if cookie.blank?

    user = model.serialize_from_cookie(*cookie)
    user if user&.active_for_authentication?
  end

  def self.nonrenewing_refresh?(env)
    env["REQUEST_METHOD"] == "POST" &&
      request_path(env).sub(%r{\.[^/.]+\z}, "") == PATH &&
      !ApiMaker::Configuration.current.renew_session_on_status
  end

  def self.status_path?(env)
    request_path(env) == PATH
  end

  def self.request_path(env)
    "#{env["SCRIPT_NAME"]}#{env["PATH_INFO"]}".delete_suffix("/")
  end

  private_class_method :last_request_at, :remembered_user, :request_path, :status_path?
end
