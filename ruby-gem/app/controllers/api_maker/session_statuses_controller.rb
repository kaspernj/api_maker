class ApiMaker::SessionStatusesController < ActionController::Base # rubocop:disable Rails/ApplicationController
  skip_before_action :verify_authenticity_token, raise: false

  def show
    response.headers["Cache-Control"] = "no-store"

    scopes = Devise.mappings.transform_values do |mapping|
      user = ApiMaker::SessionStatusRequest.probe_user(request, scope: mapping.name)
      {primary_key: user&.public_send(mapping.to.primary_key), signed_in: user.present?}
    end

    render json: {scopes:}
  end

  def create
    if ApiMaker::SessionStatusRequest.nonrenewing_refresh?(request.env)
      Devise.mappings.each_key do |scope|
        ApiMaker::SessionStatusRequest.authenticate(request, scope:)
      end
    end

    render json: ApiMaker::SessionStatusResult.new(controller: self).result
  end
end
