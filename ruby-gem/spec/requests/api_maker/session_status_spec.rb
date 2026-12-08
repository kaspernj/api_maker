require "rails_helper"

describe "api maker session status" do
  include Devise::Test::IntegrationHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user) }
  let(:status_path) { "/api_maker/session_statuses" }

  before do
    host! "127.0.0.1"
    # The dummy app's browser cookie expires after seven seconds. Keep the
    # cookie valid while the server's independent inactivity deadline passes.
    allow(User).to receive(:timeout_in).and_return(4.seconds)
  end

  it "returns only status for an anonymous browser without setting cookies" do
    get status_path

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("scopes" => {"user" => {"primary_key" => nil, "signed_in" => false}})
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Set-Cookie"]).to be_nil
  end

  it "preserves the original Devise activity timestamp and avoids session writes" do
    sign_in user
    post status_path

    original_activity = session.fetch("warden.user.user.session").fetch("last_request_at")
    deadline = Time.zone.at(original_activity) + user.timeout_in

    travel_to(deadline - 1.second) do
      expect(ApiMaker::SessionShadowStore).not_to receive(:persist!)

      get status_path

      expect(response.parsed_body).to eq("scopes" => {"user" => {"primary_key" => user.id, "signed_in" => true}})
      expect(session.fetch("warden.user.user.session").fetch("last_request_at")).to eq(original_activity)
      expect(response.headers["Set-Cookie"]).to be_nil
    end
  end

  it "renews the activity clock on status POST by default" do
    sign_in user
    post status_path
    original_activity = session.fetch("warden.user.user.session").fetch("last_request_at")

    travel_to(Time.zone.at(original_activity) + 1.second) do
      post status_path

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("devise")).to include("renew_session_on_status" => true)
      expect(session.fetch("warden.user.user.session").fetch("last_request_at")).to eq(original_activity + 1)
    end
  end

  context "with renewal disabled" do
    before do
      allow(ApiMaker::Configuration.current).to receive(:renew_session_on_status).and_return(false)
    end

    it "reports expiry at the original deadline and then refreshes CSRF for sign-in" do
      post status_path
      csrf_token = response.parsed_body.fetch("csrf_token")
      post "/users/sign_in",
        params: {user: {email: user.email, password: "password.123"}},
        headers: {"X-CSRF-Token" => csrf_token}
      expect(response).to have_http_status(:found)

      original_activity = session.fetch("warden.user.user.session").fetch("last_request_at")

      travel_to(Time.zone.at(original_activity) + 1.second) do
        get status_path
        expect(response.parsed_body.fetch("scopes").fetch("user")).to include("signed_in" => true)

        post "#{status_path}.json"
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.fetch("devise")).to include("renew_session_on_status" => false)
        expect(session.fetch("warden.user.user.session").fetch("last_request_at")).to eq(original_activity)
      end

      travel_to(Time.zone.at(original_activity) + user.timeout_in + 1.second) do
        get status_path

        expect(response.parsed_body.fetch("scopes").fetch("user")).to eq("primary_key" => nil, "signed_in" => false)
        expect(response.headers["Set-Cookie"]).to be_nil

        post status_path

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.fetch("scopes").fetch("user")).to include("signed_in" => false)
        expect(response.parsed_body.fetch("csrf_token")).to be_present
      end
    end
  end
end
