require "rails_helper"

describe ApiMaker::SessionShadowMiddleware do
  let(:app) { proc { |_env| [200, {}, ["ok"]] } }
  let(:middleware) { described_class.new(app) }
  let(:session) do
    {
      "session_id" => "session-id-1",
      "locale" => "en"
    }
  end
  let(:request) { instance_double(ActionDispatch::Request, session:) }

  it "loads and persists the request session around the app call" do
    expect(ActionDispatch::Request).to receive(:new).with({}).and_return(request)
    expect(ApiMaker::SessionShadowStore).to receive(:load!).with(request:)
    expect(ApiMaker::SessionShadowStore).to receive(:skip_stale_session_cookie!).with(request:)
    expect(ApiMaker::SessionShadowStore).to receive(:persist!).with(request:)

    expect(middleware.call({})).to eq([200, {}, ["ok"]])
  end

  it "decides on the session cookie after the app call, so a rotation the app performed is visible before the session middleware commits" do
    calls = []
    ordered_middleware = described_class.new(proc {
      calls << :app
      [200, {}, ["ok"]]
    })

    allow(ActionDispatch::Request).to receive(:new).and_return(request)
    allow(ApiMaker::SessionShadowStore).to receive(:load!) { calls << :load }
    allow(ApiMaker::SessionShadowStore).to receive(:skip_stale_session_cookie!) { calls << :skip }
    allow(ApiMaker::SessionShadowStore).to receive(:persist!) { calls << :persist }

    expect(ordered_middleware.call({})).to eq([200, {}, ["ok"]])
    expect(calls).to eq([:load, :app, :skip, :persist])
  end
end
