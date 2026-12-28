module Api
  module V1
    module Authenticated
      class ApiKeysController < ApplicationController
        skip_before_action :doorkeeper_authorize!
        before_action :authorize_api_keys_scope!, prepend: true

        def index
          render json: { token: api_key.token }
        end

        private

        def authorize_api_keys_scope!
          # Apps from before the scope keep their old access, which any default-scope token had.
          return doorkeeper_authorize! if doorkeeper_token&.application&.legacy_api_keys_access?

          doorkeeper_authorize! OauthApplication::API_KEYS_SCOPE
        end

        def api_key
          @api_key ||= current_user.api_keys.first || current_user.api_keys.create!
        end
      end
    end
  end
end
