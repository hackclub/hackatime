module Api
  module V1
    module Authenticated
      class HoursController < ApplicationController
        require_oauth_scope :read

        def index
          start_date = params[:start_date]&.to_date || 7.days.ago.to_date
          end_date = params[:end_date]&.to_date || Date.current

          total_seconds = current_user.heartbeats
                                      .where("time >= ? AND time < ?", start_date.beginning_of_day.to_i, (end_date + 1.day).beginning_of_day.to_i)
                                      .duration_seconds

          render json: {
            start_date: start_date,
            end_date: end_date,
            total_seconds: total_seconds
          }
        end
      end
    end
  end
end
