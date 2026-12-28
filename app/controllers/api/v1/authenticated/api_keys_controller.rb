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
          # A token needs any one of these. Apps from before the scope keep their
          # old access, which any default-scope token had.
          scopes = [ OauthApplication::API_KEYS_SCOPE ]
          scopes += Doorkeeper.config.default_scopes.to_a if doorkeeper_token&.application&.legacy_api_keys_access?(doorkeeper_token)
          doorkeeper_authorize!(*scopes)
        end

        def api_key
          @api_key ||= ApiKey.issue_for!(current_user, doorkeeper_token.application)
        end
      end
    end
  end
end
