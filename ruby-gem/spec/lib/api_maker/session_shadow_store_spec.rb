require "rails_helper"

SessionShadowStoreSpecSessionId = Struct.new(:public_id)

class SessionShadowStoreSpecSession < Hash
  attr_accessor :id
end

describe ApiMaker::SessionShadowStore do
  let(:session_id) { "old-session-id" }
  let(:session_object_id) { SessionShadowStoreSpecSessionId.new(session_id) }
  let(:request_env) { {} }
  let(:session_options) { {} }
  let(:session) do
    SessionShadowStoreSpecSession.new.tap do |session_hash|
      session_hash.id = session_object_id
      session_hash["locale"] = "en"
    end
  end
  let(:request) { instance_double(ActionDispatch::Request, env: request_env, session:, session_options:) }

  before do
    Rails.cache.clear
    described_class.reset_shared_cache_store_check!
  end

  it "persists the current session data in the cache" do
    described_class.persist!(request:)

    expect(
      Rails.cache.read(described_class.cache_key(session_id))
    ).to eq({"locale" => "en"})
  end

  it "loads cached session data back into the request session" do
    Rails.cache.write(
      described_class.cache_key(session_id),
      {"locale" => "da"},
      expires_in: described_class::EXPIRES_IN
    )

    expect(session).to receive(:clear)
    expect(session).to receive(:update).with({"locale" => "da"})

    described_class.load!(request:)
  end

  it "clears keys that were removed from the cached session data" do
    session["warden.user.user.key"] = "stale-auth-data"

    Rails.cache.write(
      described_class.cache_key(session_id),
      {},
      expires_in: described_class::EXPIRES_IN
    )

    described_class.load!(request:)

    expect(session).not_to have_key("warden.user.user.key")
  end

  it "preserves the live session CSRF token instead of clobbering it with the cached copy" do
    session["_csrf_token"] = "live-token"

    Rails.cache.write(
      described_class.cache_key(session_id),
      {"locale" => "da", "_csrf_token" => "stale-cached-token"},
      expires_in: described_class::EXPIRES_IN
    )

    described_class.load!(request:)

    expect(session["_csrf_token"]).to eq("live-token")
    expect(session["locale"]).to eq("da")
  end

  it "still syncs the warden session keys from the cache on load" do
    Rails.cache.write(
      described_class.cache_key(session_id),
      {"warden.user.user.key" => ["User", "123"]},
      expires_in: described_class::EXPIRES_IN
    )

    described_class.load!(request:)

    expect(session["warden.user.user.key"]).to eq(["User", "123"])
  end

  it "uses the cached CSRF token when the live session has none" do
    Rails.cache.write(
      described_class.cache_key(session_id),
      {"_csrf_token" => "cached-token"},
      expires_in: described_class::EXPIRES_IN
    )

    described_class.load!(request:)

    expect(session["_csrf_token"]).to eq("cached-token")
  end

  it "persists under both the loaded session id and the current session id when the session rotates" do
    Rails.cache.write(
      described_class.cache_key("old-session-id"),
      {"locale" => "en"},
      expires_in: described_class::EXPIRES_IN
    )

    described_class.load!(request:)

    session.id = SessionShadowStoreSpecSessionId.new("new-session-id")
    session["warden.user.user.key"] = ["User", "123"]

    described_class.persist!(request:)

    expect(
      Rails.cache.read(described_class.cache_key("old-session-id"))
    ).to include("warden.user.user.key" => ["User", "123"])
    expect(
      Rails.cache.read(described_class.cache_key("new-session-id"))
    ).to include("warden.user.user.key" => ["User", "123"])
  end

  describe "superseded sessions" do
    before do
      request_env[described_class::LOADED_SESSION_ID_ENV_KEY] = session_id
    end

    it "records the session id the browser holds as superseded when the app rotated the session through Warden" do
      session_options[:renew] = true

      described_class.persist!(request:)

      expect(Rails.cache.read(described_class.superseded_cache_key(session_id))).to be_truthy
    end

    it "records the session id the browser holds as superseded when the id was already swapped by reset_session" do
      described_class.load!(request:)
      session.id = SessionShadowStoreSpecSessionId.new("new-session-id")

      described_class.persist!(request:)

      expect(Rails.cache.read(described_class.superseded_cache_key(session_id))).to be_truthy
      expect(Rails.cache.read(described_class.superseded_cache_key("new-session-id"))).to be_falsey
    end

    it "records nothing when the response leaves the session id alone" do
      described_class.persist!(request:)

      expect(Rails.cache.read(described_class.superseded_cache_key(session_id))).to be_falsey
    end

    it "skips the session cookie for a request whose session id another response already replaced" do
      Rails.cache.write(described_class.superseded_cache_key(session_id), true, expires_in: described_class::EXPIRES_IN)

      described_class.skip_stale_session_cookie!(request:)

      expect(session_options[:skip]).to be(true)
    end

    it "leaves the session cookie alone while the session id it loaded is still the current one" do
      described_class.skip_stale_session_cookie!(request:)

      expect(session_options).to be_empty
    end

    it "leaves the session cookie alone for a request that rotates the session itself, because that cookie is the one the browser has to keep" do
      Rails.cache.write(described_class.superseded_cache_key(session_id), true, expires_in: described_class::EXPIRES_IN)
      session_options[:renew] = true

      described_class.skip_stale_session_cookie!(request:)

      expect(session_options[:skip]).to be_falsey
    end

    it "replaces frozen session options instead of mutating them, the same escape hatch Warden uses" do
      Rails.cache.write(described_class.superseded_cache_key(session_id), true, expires_in: described_class::EXPIRES_IN)
      frozen_options = {}.freeze
      allow(request).to receive(:session_options).and_return(frozen_options)
      expect(request).to receive(:session_options=).with(include(skip: true))

      described_class.skip_stale_session_cookie!(request:)

      expect(frozen_options).to be_frozen
    end

    it "does not skip when the request carries no session cookie at all" do
      request_env.delete(described_class::LOADED_SESSION_ID_ENV_KEY)

      described_class.skip_stale_session_cookie!(request:)

      expect(session_options).to be_empty
    end
  end

  describe "rewriting the shadow copy" do
    it "does not write back the copy a request only read, so a concurrent sign-in survives it" do
      Rails.cache.write(
        described_class.cache_key(session_id),
        {"locale" => "en"},
        expires_in: described_class::EXPIRES_IN
      )

      described_class.load!(request:)

      # Another response signed the user in for the same session id while this
      # request was still running.
      Rails.cache.write(
        described_class.cache_key(session_id),
        {"locale" => "en", "warden.user.user.key" => ["User", "123"]},
        expires_in: described_class::EXPIRES_IN
      )

      described_class.persist!(request:)

      expect(
        Rails.cache.read(described_class.cache_key(session_id))
      ).to include("warden.user.user.key" => ["User", "123"])
    end

    it "writes the shadow copy when this request changed the session" do
      Rails.cache.write(
        described_class.cache_key(session_id),
        {"locale" => "en"},
        expires_in: described_class::EXPIRES_IN
      )

      described_class.load!(request:)

      session["locale"] = "da"

      described_class.persist!(request:)

      expect(
        Rails.cache.read(described_class.cache_key(session_id))
      ).to eq({"locale" => "da"})
    end

    it "writes the shadow copy when the request found no copy to compare against" do
      described_class.load!(request:)

      described_class.persist!(request:)

      expect(
        Rails.cache.read(described_class.cache_key(session_id))
      ).to eq({"locale" => "en"})
    end

    it "writes the shadow copy for a rotating request even when it changed nothing else" do
      Rails.cache.write(
        described_class.cache_key(session_id),
        {"locale" => "en"},
        expires_in: described_class::EXPIRES_IN
      )

      described_class.load!(request:)

      session_options[:renew] = true

      described_class.persist!(request:)

      expect(
        Rails.cache.read(described_class.cache_key(session_id))
      ).to eq({"locale" => "en"})
      expect(Rails.cache.read(described_class.superseded_cache_key(session_id))).to be_truthy
    end

    it "does not count the CSRF token load! kept over the cached copy as a change" do
      session["_csrf_token"] = "live-token"

      Rails.cache.write(
        described_class.cache_key(session_id),
        {"locale" => "en", "_csrf_token" => "cached-token"},
        expires_in: described_class::EXPIRES_IN
      )

      described_class.load!(request:)

      described_class.persist!(request:)

      expect(
        Rails.cache.read(described_class.cache_key(session_id))
      ).to eq({"locale" => "en", "_csrf_token" => "cached-token"})
    end
  end

  describe "unsupported cache stores" do
    it "raises when Rails.cache is a per-process memory store because shadow-session data cannot cross Puma workers" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)

      expect { described_class.persist!(request:) }
        .to raise_error(ApiMaker::SessionShadowStore::UnsupportedCacheStoreError, /ActiveSupport::Cache::MemoryStore/)
    end

    it "raises when Rails.cache is a null store because nothing is actually persisted" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::NullStore.new)

      expect { described_class.load!(request:) }
        .to raise_error(ApiMaker::SessionShadowStore::UnsupportedCacheStoreError, /ActiveSupport::Cache::NullStore/)
    end

    it "re-checks and passes after the memoized unsupported result is reset with a shared store in place" do
      expect(Rails).to receive(:cache).at_least(:once).and_return(ActiveSupport::Cache::MemoryStore.new)
      expect { described_class.persist!(request:) }
        .to raise_error(ApiMaker::SessionShadowStore::UnsupportedCacheStoreError)

      described_class.reset_shared_cache_store_check!
      RSpec::Mocks.space.proxy_for(Rails).reset

      expect { described_class.persist!(request:) }.not_to raise_error
    end
  end
end
