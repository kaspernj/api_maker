require "rails_helper"

describe "Browser spec sessions" do
  let(:session_key) { Rails.application.config.session_options.fetch(:key) }

  it "suppresses session cookies written for the session superseded by a test login" do
    host! "127.0.0.1"
    user = create(:user)
    user_session = {"warden.user.user.key" => User.serialize_into_session(user)}
    get RackSessionAccess.path
    old_cookie = cookies[session_key]
    expect(old_cookie).to be_present

    header = ApiMaker::SpecHelper::BrowserSession::Middleware::ROTATE_HEADER
    put RackSessionAccess.path, params: {data: RackSessionAccess.encode(user_session)}, headers: {header => "true"}
    expect(response).to have_http_status(:found)

    get "#{RackSessionAccess.path}.raw"
    expect(RackSessionAccess.decode(response.body[/<pre>(.*)<\/pre>/m, 1])).to include(user_session)

    stale_client = open_session
    stale_client.host! "127.0.0.1"
    stale_client.cookies[session_key] = old_cookie
    stale_client.get RackSessionAccess.path

    expect(stale_client.response).to have_http_status(:ok)
    expect(stale_client.response.cookies).not_to have_key(session_key)
  end
end
