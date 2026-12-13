module Api
  module V1
    class BadgesController < ApplicationController
      skip_before_action :verify_authenticity_token
      before_action :set_badge_user

      MAX_LISTED_PROJECTS = 20

      # GET /api/v1/badge/:user_id/project/*project
      #
      # Generates a shields.io badge showing coding time for one project, or
      # summed across a comma-separated list of projects.
      def project
        render_badge(legacy_project_names("project/#{params[:project]}").presence ||
          heartbeat_project_names(params[:project]).presence ||
          listed_project_names)
      end

      # GET /api/v1/badge/:user_id/repo/:owner/:name
      #
      # Generates a shields.io badge showing coding time summed across every
      # project linked to the repository.
      def repo
        render_badge(legacy_project_names("repo/#{params[:owner]}/#{params[:name]}").presence ||
          repo_project_names(params[:owner], params[:name]))
      end

      # GET /api/v1/badge/:user_id/*project
      #
      # Legacy route. Project can be a project name ("hackatime") or owner/repo
      # ("hackclub/hackatime"). An exact project name wins over owner/repo.
      def show
        render_badge(legacy_project_names(params[:project]))
      end

      private

      # Badges made before the project/ and repo/ routes existed may start with
      # those words, so the new routes try the legacy lookup first and keep
      # their meaning.
      def legacy_project_names(path)
        project_names = heartbeat_project_names(path)
        return project_names if project_names.any? || !path.include?("/")

        repo_project_names(*path.split("/", 2))
      end

      # Supports lookup by slack_uid, username, or internal id.
      def set_badge_user
        identifier = params[:user_id]
        @user = User.find_by(slack_uid: identifier) ||
          User.find_by(username: identifier) ||
          (identifier.match?(/^\d+$/) && User.find_by(id: identifier))

        return render_not_found_json("User not found") unless @user
        render_forbidden("User has disabled public stats") unless @user.allow_public_stats_lookup
      end

      def heartbeat_project_names(name)
        @user.heartbeats.where(project: name).exists? ? [ name ] : []
      end

      # Comma-separated names, as in the dashboard's project filter. Splits the
      # raw path so a comma inside a name can be sent as %2C. Names without
      # heartbeats are skipped.
      def listed_project_names
        raw_list = request.path.sub(%r{\A.*?/badge/[^/]+/project/}, "")
        names = raw_list.split(",").map { |name| Rack::Utils.unescape_path(name).strip }
                        .compact_blank.uniq.first(MAX_LISTED_PROJECTS)
        names.length > 1 ? names.flat_map { |name| heartbeat_project_names(name) } : []
      end

      def repo_project_names(owner, name)
        @user.project_repo_mappings.joins(:repository)
             .where(repositories: { owner: owner, name: name })
             .pluck(:project_name)
      end

      def render_badge(project_names)
        return render_not_found_json("Project not found") if project_names.empty?

        # Sum per project so gaps between different projects' sessions don't count.
        seconds = @user.heartbeats.where(project: project_names).group(:project).duration_seconds.values.sum
        return head :bad_request if seconds <= 0

        # Handle aliases (comma-separated project names to sum)
        if params[:aliases].present?
          alias_names = params[:aliases].split(",").map(&:strip) - project_names
          seconds += @user.heartbeats.where(project: alias_names).duration_seconds
        end

        label = params[:label] || "hackatime"
        color = params[:color] || "blue"
        shields_url = "https://img.shields.io/badge/#{ERB::Util.url_encode(label)}-#{ERB::Util.url_encode(format_duration(seconds))}-#{ERB::Util.url_encode(color)}"

        # Pass through any extra shields.io params (style, logo, etc.)
        params.to_unsafe_h.except(:controller, :action, :user_id, :project, :owner, :name, :label, :color, :aliases, :format)
              .each { |k, v| shields_url += "&#{ERB::Util.url_encode(k)}=#{ERB::Util.url_encode(v)}" }

        redirect_to shields_url, allow_other_host: true, status: :temporary_redirect
      end

      def format_duration(seconds)
        hours = seconds / 3600
        minutes = (seconds % 3600) / 60
        hours > 0 ? "#{hours}h #{minutes}m" : "#{minutes}m"
      end
    end
  end
end
