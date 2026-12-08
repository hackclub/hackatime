module Api
  module Admin
    module V1
      class PoisonsController < Api::Admin::V1::ApplicationController
        MAX_RAW_DATE_LENGTH = 40

        require_admin_api_key_scope "poisons:read", only: :show
        require_admin_api_key_scope "poisons:write", only: %i[create destroy]
        before_action :require_poison_permission
        before_action :set_user

        def create
          start = poison_params[:start_date]
          if poison_params.key?(:start_date)
            if poison_params[:end_date].blank? || poison_params[:date].present?
              return render_error("start_date must be sent with end_date, not date")
            end
            return render_error("start_date is invalid") if start.blank?
          end

          cutoff = cutoff_date
          return render_error("date is required") if cutoff.blank?

          poison = @user.apply_poison!(cutoff, start:, reason: poison_params[:reason], by: current_user)

          render json: { success: true, user_id: @user.id, **poison_json(poison) }, status: :created
        rescue ArgumentError => e
          if e.message.include?("before")
            render_error("start_date must be before end_date")
          else
            field = e.message.start_with?("start") ? "start_date" : "date"
            render_error(e.message.include?("future") ? "#{field} cannot be in the future" : "#{field} is invalid")
          end
        end

        def show
          poison = @user.active_poison
          render json: { user_id: @user.id, poisoned: poison.present?, **poison_json(poison) }
        end

        def destroy
          unless @user.remove_poison!(by: current_user)
            # already_unbanned is the old name, kept for existing clients.
            return render json: { success: true, user_id: @user.id, poisoned_until: nil, already_unpoisoned: true, already_unbanned: true }
          end

          render json: { success: true, user_id: @user.id, poisoned_until: nil }
        end

        private

        def require_poison_permission
          render_unauthorized("lmao no perms") unless current_user&.admin_level.in?(%w[admin superadmin ultraadmin])
        end

        def set_user
          @user = User.lookup_by_identifier(params[:hackatime_id].to_s)
          render_not_found_json("User not found") unless @user
        end

        def poison_params = params.permit(:date, :start_date, :end_date, :reason)

        def cutoff_date
          permitted = poison_params
          return permitted[:date] if permitted[:date].present?
          return permitted[:end_date] if permitted[:end_date].present?

          raw = request.raw_post.to_s.strip
          return if raw.blank? || raw.length > MAX_RAW_DATE_LENGTH
          raw unless raw.start_with?("{", "[")
        end

        def poison_json(poison)
          {
            poisoned_from: poison&.starts_at&.iso8601,
            poisoned_until: poison&.ends_at&.iso8601,
            poisoned_at: poison&.created_at&.iso8601,
            poison_reason: poison&.reason,
            hidden_heartbeats: poison ? poison.heartbeats.count : 0
          }
        end
      end
    end
  end
end
