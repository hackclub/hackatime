module Api
  module V1
    module Authenticated
      class ApiKeysController < ApplicationController
        skip_before_action :doorkeeper_authorize!
        before_action :authorize_api_keys_scope!, prepend: true

        def index
          # Removing the app revokes this token before deleting its keys, so
          # holding the token's row lock stops a key appearing after removal.
          key = doorkeeper_token.with_lock do
            ApiKey.issue_for!(current_user, doorkeeper_token.application) if doorkeeper_token.accessible?
          end
          return render(json: { error: "Unauthorized" }, status: :unauthorized) unless key

          render json: { token: key.token }
        end

        private

        def authorize_api_keys_scope!
          # A token needs any one of these. Apps from before the scope keep their
          # old access, which any default-scope token had.
          scopes = [ OauthApplication::API_KEYS_SCOPE ]
          scopes += Doorkeeper.config.default_scopes.to_a if doorkeeper_token&.application&.legacy_api_keys_access?(doorkeeper_token)
          doorkeeper_authorize!(*scopes)
        end
      end
    end
  end
end
