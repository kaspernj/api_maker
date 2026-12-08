require "rails_helper"

describe "api maker - session cookie and a sign-in rotation" do
  let(:user) { create(:user) }

  # The whole session lives in the cookie and the session middleware rewrites it
  # on every response, so two overlapping requests from one browser are
  # last-writer-wins. A sign-in in one window rotates the session id while
  # another window still has requests in flight carrying the pre-sign-in cookie;
  # whichever response lands last decides whether the browser stays signed in.
  it "does not let a request carrying the pre-sign-in cookie overwrite the signed-in session cookie" do
    host! "127.0.0.1"

    post "/api_maker/session_statuses"
    anonymous_cookie = response.cookies["_my_session"]
    csrf_token = response.parsed_body.fetch("csrf_token")
    expect(anonymous_cookie).to be_present

    post "/users/sign_in",
      params: {user: {email: user.email, password: "password.123"}},
      headers: {"X-CSRF-Token" => csrf_token}
    signed_in_cookie = response.cookies["_my_session"]

    expect(response).to have_http_status(:found)
    expect(signed_in_cookie).to be_present
    expect(signed_in_cookie).not_to eq(anonymous_cookie)

    # A request that started before the sign-in and still carries the cookie the
    # browser held at that point.
    cookies["_my_session"] = anonymous_cookie

    post "/api_maker/session_statuses"

    expect(response).to have_http_status(:ok)
    expect(response.cookies).not_to include("_my_session")

    # The sign-in response put its cookie in the jar and the late request left it
    # alone, so the next request carries the rotated id and is served normally.
    cookies["_my_session"] = signed_in_cookie

    post "/api_maker/session_statuses"

    expect(response.parsed_body.dig("scopes", "user", "signed_in")).to be(true)
    expect(response.cookies).to include("_my_session")
  end
end
