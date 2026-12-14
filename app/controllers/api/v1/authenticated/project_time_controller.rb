module Api
  module V1
    module Authenticated
      class ProjectTimeController < ApplicationController
        include ProjectTimeReport

        require_oauth_scope :read

        def show
          render_project_time(current_user)
        end
      end
    end
  end
end
