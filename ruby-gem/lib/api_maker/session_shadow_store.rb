class ApiMaker::SessionShadowStore
  CACHE_KEY_PREFIX = "api-maker-session-shadow-store".freeze
  SUPERSEDED_CACHE_KEY_PREFIX = "api-maker-session-shadow-store-superseded".freeze
  EXPIRES_IN = 12 * 60 * 60
  LOADED_SESSION_ID_ENV_KEY = "api_maker.session_shadow_store.loaded_session_id".freeze
  LOADED_SESSION_DATA_ENV_KEY = "api_maker.session_shadow_store.loaded_session_data".freeze
  # Cache stores that are either per-process or no-op, neither of which can
  # carry the shadow session between the HTTP sign-in worker and the cable
  # worker. We fail loud rather than appear to work and silently drop sign-ins.
  UNSUPPORTED_CACHE_STORE_NAMES = %w[
    ActiveSupport::Cache::MemoryStore
    ActiveSupport::Cache::NullStore
  ].freeze

  def self.load!(request:)
    ensure_shared_cache_store!
    session_data = read(request:)
    return if session_data.nil?

    # The shadow store mirrors the session so ActionCable / cross-worker auth
    # can be restored, but the CSRF token is bound to the browser's session
    # cookie: it is what the meta tag and every signed form were rendered
    # against. Replacing the live `"_csrf_token"` with the cached copy
    # desyncs the session from the token the client already holds, so every
    # subsequent request (and the CSRF-exempt session_statuses re-fetch) is
    # validated against a stale value and fails with invalid_authenticity_token.
    # Preserve the request's own CSRF token across the clobber.
    live_csrf_token = request.session["_csrf_token"]

    request.session.clear
    request.session.update(session_data)

    request.session["_csrf_token"] = live_csrf_token if live_csrf_token.present?

    # The state this request actually starts serving with, kept so persist!
    # can tell a request that changed the session from one that only read it.
    # Recorded only when a shadow copy was loaded: a request that found no
    # copy has nothing to compare against and has to write one.
    request.env[LOADED_SESSION_DATA_ENV_KEY] = request.session.to_hash.dup
  end

  def self.persist!(request:)
    ensure_shared_cache_store!
    if write_shadow_session?(request:)
      session_ids_for_write(request:).each do |session_id|
        Rails.cache.write(cache_key(session_id), request.session.to_hash, expires_in: EXPIRES_IN)
      end
    end

    supersede_loaded_session!(request:) if session_rotating?(request:)
  end

  # Whether this response may rewrite the shadow copy of the session.
  #
  # Every request carrying a session id shares one shadow copy, and a browser
  # keeps several of them in flight at once, so the copy is last-writer-wins
  # in exactly the way the cookie jar is. A response that changed nothing has
  # nothing to contribute: writing back the copy it loaded re-publishes state
  # that is, by definition, older than whatever another response committed
  # while it was running.
  #
  # That is how a sign-in gets undone. The sign-in window rotates the session
  # while the other windows still have requests in flight carrying the
  # pre-sign-in copy, and the last of those to finish writes the anonymous
  # session back over the signed-in one. Every later request on that id is
  # then loaded into the anonymous state, so its ability checks run as if
  # nobody had signed in and its own signed-in cookie is discarded.
  def self.write_shadow_session?(request:)
    return true if session_rotating?(request:)

    loaded_session_data = request.env[LOADED_SESSION_DATA_ENV_KEY]
    return true if loaded_session_data.nil?

    loaded_session_data != request.session.to_hash
  end

  # The whole session lives in the cookie and the session middleware rewrites
  # it on every response — Rack commits a cookie whenever a session was
  # *loaded*, not only when it changed — so overlapping requests from one
  # browser are last-writer-wins on the cookie jar.
  #
  # A sign-in rotates the session id in the window that performed it (Devise ->
  # Warden `set_user`), while the other windows still have requests in flight
  # carrying the pre-sign-in cookie. When one of those lands last it writes the
  # old, anonymous cookie over the new signed-in one and the user is signed out
  # again. Recording the replaced id here lets those requests drop their cookie
  # instead (see skip_stale_session_cookie!).
  def self.supersede_loaded_session!(request:)
    loaded_session_id = request.env[LOADED_SESSION_ID_ENV_KEY]
    return if loaded_session_id.blank?

    Rails.cache.write(superseded_cache_key(loaded_session_id), true, expires_in: EXPIRES_IN)
  end

  # Whether this response is about to replace the session id the browser
  # currently holds.
  #
  # Warden only signals the rotation as `options[:renew]`: the session store
  # mints the new id when it commits, which happens after this middleware
  # returns, so the new id is not observable yet. `reset_session`-style
  # rotations have already swapped the id by now, so both are checked.
  def self.session_rotating?(request:)
    options = request.session_options
    return true if options && (options[:renew] || options[:drop])

    loaded_session_id = request.env[LOADED_SESSION_ID_ENV_KEY]
    current_session_id = session_id_for(request:)

    loaded_session_id.present? && current_session_id.present? && loaded_session_id != current_session_id
  end

  # Drops this response's session cookie when another response has already
  # replaced the session id it loaded. The response body is untouched: only the
  # Set-Cookie is suppressed, so the browser keeps the newer cookie.
  #
  # A request that rotates the session itself is never skipped — its cookie is
  # the one the browser has to end up with.
  def self.skip_stale_session_cookie!(request:)
    loaded_session_id = request.env[LOADED_SESSION_ID_ENV_KEY]
    return if loaded_session_id.blank?
    return if session_rotating?(request:)
    return unless Rails.cache.read(superseded_cache_key(loaded_session_id))

    session_options = request.session_options

    # Warden replaces the options with a frozen copy when it finds them frozen,
    # so the same escape hatch is needed here.
    if session_options.frozen?
      request.session_options = session_options.to_hash.merge(skip: true)
    else
      session_options[:skip] = true
    end
  end

  def self.read(request:)
    session_id = session_id_for(request:)
    return if session_id.blank?

    request.env[LOADED_SESSION_ID_ENV_KEY] = session_id
    Rails.cache.read(cache_key(session_id))
  end

  # Raises if Rails.cache is a per-process / no-op store that can't carry
  # shadow-session data between Puma workers. ApiMaker's Devise sign-in path
  # writes the warden session through Rails.cache on an HTTP request and then
  # reads it back from a cable request; with `:memory_store` the HTTP write
  # lands in one worker's memory and the cable read lands in another worker
  # that has never seen it, so sign-in silently fails and every subsequent
  # ability check runs as anonymous.
  #
  # Called on every load!/persist! but short-circuits after the first check
  # passes so it is cheap on the hot path.
  def self.ensure_shared_cache_store!
    return if @shared_cache_store_verified

    cache_class_name = Rails.cache.class.name
    if UNSUPPORTED_CACHE_STORE_NAMES.include?(cache_class_name)
      raise ApiMaker::SessionShadowStore::UnsupportedCacheStoreError, <<~MSG
        ApiMaker::SessionShadowStore requires a Rails.cache that is shared
        across processes, but Rails.cache is #{cache_class_name}.

        Under clustered Puma, HTTP sign-in writes the warden session to one
        worker's cache while the ActionCable Devise::PersistSession command
        reads from another worker's cache and finds nothing — the websocket
        stays signed out and ability checks fall back to the anonymous ruleset,
        so signed-in users appear to be missing permissions at random.

        Use a shared store, e.g. `:file_store` for single-host development or
        `:mem_cache_store` / `:redis_cache_store` / `:solid_cache_store` for
        multi-process / multi-host deployments.
      MSG
    end

    @shared_cache_store_verified = true
  end

  # Test-only helper for resetting the memoized check.
  def self.reset_shared_cache_store_check!
    @shared_cache_store_verified = nil
  end

  class UnsupportedCacheStoreError < StandardError; end

  def self.read_signed(request: nil, token:) # rubocop:disable Lint/UnusedMethodArgument
    session_id = session_id_from_signed_token(token:)

    return if session_id.blank?

    # The token is cryptographically signed by Rails.application.message_verifier,
    # so the session_id it carries is trustworthy without cross-checking against
    # the current request's session. This allows persistSession HTTP calls to
    # resolve the user after a WebSocket sign-in where the HTTP session ID differs.
    Rails.cache.read(cache_key(session_id))
  end

  def self.signed_token_for(request:)
    session_id = session_id_for_signed_token(request:)
    return if session_id.blank?

    verifier.generate({session_id:}, purpose: CACHE_KEY_PREFIX)
  end

  def self.cache_key(session_id)
    "#{CACHE_KEY_PREFIX}:#{session_id}"
  end

  def self.superseded_cache_key(session_id)
    "#{SUPERSEDED_CACHE_KEY_PREFIX}:#{session_id}"
  end

  def self.session_id_for(request:)
    session = request.session

    if session.respond_to?(:id) && session.id
      session.id.public_id
    else
      session["session_id"]
    end
  end

  def self.session_ids_for_write(request:)
    [
      request.env[LOADED_SESSION_ID_ENV_KEY],
      session_id_for(request:)
    ].compact_blank.uniq
  end

  def self.verifier
    Rails.application.message_verifier(CACHE_KEY_PREFIX)
  end

  def self.session_id_for_signed_token(request:)
    request.env[LOADED_SESSION_ID_ENV_KEY].presence || session_id_for(request:)
  end

  def self.session_id_from_signed_token(token:)
    payload = verifier.verified(token, purpose: CACHE_KEY_PREFIX)
    return if payload.blank?

    if payload.is_a?(Hash)
      payload["session_id"] || payload[:session_id]
    else
      payload
    end
  end
end
