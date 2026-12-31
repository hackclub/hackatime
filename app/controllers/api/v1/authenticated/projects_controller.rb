module Api
  module V1
    module Authenticated
      class ProjectsController < ApplicationController
        require_oauth_scope :read

        def index
          projects = project_details.map do |project|
            {
              name: project[:name],
              total_seconds: project[:total_seconds],
              most_recent_heartbeat: project[:most_recent_heartbeat],
              languages: project[:languages],
              archived: project[:archived]
            }
          end

          render json: { projects: projects }
        end

        private

        # since/until pick which projects are listed; start/end bound their totals.
        def project_details
          return project_stats_query.project_details if params.values_at(:since, :until, :until_date).all?(&:blank?)

          names = discovery_query.project_names
          names &= params[:projects].split(",").map(&:strip) if params[:projects].present?
          # project_details treats an empty list as "all projects".
          return [] if names.empty?

          project_stats_query.project_details(names: names)
        end

        # Only the window params, or discovery would fall back to start/end.
        def discovery_query
          ProjectStatsQuery.new(
            user: current_user,
            params: params.slice(:since, :until, :until_date),
            include_archived: params[:include_archived] == "true",
            default_discovery_start: 0
          )
        end

        def project_stats_query
          @project_stats_query ||= ProjectStatsQuery.new(
            user: current_user,
            params: params,
            include_archived: params[:include_archived] == "true",
            default_discovery_start: 0,
            default_stats_start: 0
          )
        end
      end
    end
  end
end
