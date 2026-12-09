require "addressable/uri"
require "rack_session_access"

module ApiMaker::SpecHelper::BrowserSession
  autoload :Middleware, "#{__dir__}/browser_session/middleware"

  class SessionUpdateError < RuntimeError; end

  def login_as(user, scope: Devise::Mapping.find_scope!(user))
    session_key = "warden.user.#{scope}.key"
    update_rack_session({session_key => user.class.serialize_into_session(user)}, rotate: true)
  end

  def update_rack_session(session_data, rotate: false)
    page.visit RackSessionAccess.path unless browser_on_session_origin?

    failure = nil
    WaitUtil.wait_for_condition("rack session to be updated", delay_sec: 0.2, timeout_sec: page.config.default_max_wait_time) do
      failure = browser_session_update_failure(session_data, rotate:)
      failure.nil?
    end
  rescue WaitUtil::TimeoutError
    raise SessionUpdateError, failure || "rack session was not updated"
  end

private

  def browser_on_session_origin?
    target = Addressable::URI.parse(page.config.app_host || page.server&.base_url || page.config.default_host)
    target.port ||= page.server&.port if page.config.always_include_port
    Addressable::URI.parse(page.current_url).origin == target.origin
  end

  def browser_session_update_failure(session_data, rotate:)
    status, raw_session = write_browser_session(session_data, rotate:)
    return "rack session update answered #{status}" unless status == "opaqueredirect"

    encoded_session = raw_session&.match(/<pre>(.*)<\/pre>/m)&.[](1)
    return "rack session read-back did not contain session data" unless encoded_session

    written_session = RackSessionAccess.decode(encoded_session)
    unconfirmed_key = session_data.keys.find { |key| written_session[key.to_s] != session_data[key] }
    unconfirmed_key && "rack session did not store #{unconfirmed_key.inspect}"
  end

  def write_browser_session(session_data, rotate:)
    data = RackSessionAccess.encode(session_data)
    headers = rotate ? {Middleware::ROTATE_HEADER => "true"} : {}

    page.driver.browser.execute_async_script(<<~JAVASCRIPT, RackSessionAccess.path, data, headers)
      const [path, data, headers, done] = arguments;
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 5000);
      const body = new URLSearchParams({data});

      // RackSessionAccess redirects to the current session URL after a successful write.
      fetch(path, {method: "PUT", body, headers, redirect: "manual", signal: controller.signal}).then(async (write) => {
        if (write.type !== "opaqueredirect") return [write.status, null];

        const read = await fetch(`${path}.raw`, {cache: "no-store", signal: controller.signal});
        if (!read.ok) return [`read-back HTTP ${read.status}`, null];

        return [write.type, await read.text()];
      }).catch((error) => [String(error), null]).then((result) => {
        clearTimeout(timeout);
        done(result);
      });
    JAVASCRIPT
  end
end
