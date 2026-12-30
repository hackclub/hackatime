class Api::V1::My::HeartbeatsController < ApplicationController
  include ActionView::Helpers::DateHelper
  before_action :ensure_authenticated!

  def most_recent
    scope = current_user.heartbeats.order(time: :desc)

    if params[:source_type].present?
      scope = scope.where(source_type: params[:source_type])
    else
      scope = scope.where.not(source_type: :test_entry)
    end

    scope = scope.where("LOWER(editor) = ?", params[:editor].downcase) if params[:editor].present?

    heartbeat = scope.first

    render json: {
      has_heartbeat: heartbeat.present?,
      heartbeat: heartbeat,
      editor: heartbeat&.editor,
      time_ago: heartbeat.present? ? time_ago_in_words(Time.at(heartbeat.time)) + " ago" : nil
    }
  end

  def index
    start_time = params[:start_time].present? ? Time.parse(params[:start_time]) : Time.current.beginning_of_day
    end_time_is_default = params[:end_time].blank?
    end_time = params[:end_time].present? ? Time.parse(params[:end_time]) : Time.current.end_of_day
    query_end_time = end_time_is_default ? (end_time.to_date + 1).beginning_of_day : end_time

    heartbeats = current_user.heartbeats
    heartbeats = if end_time_is_default
      heartbeats.where("time >= ? AND time < ?", start_time.to_f, query_end_time.to_f)
    else
      heartbeats.where("time >= ? AND time <= ?", start_time.to_f, end_time.to_f)
    end
    heartbeats = heartbeats.order(time: :asc)

    render json: {
      start_time: start_time, end_time: end_time,
      total_seconds: heartbeats.duration_seconds, heartbeats: heartbeats
    }
  end

  private

  def ensure_authenticated!
    @current_user = api_user_from_credentials(
      oauth_scopes: [ "read" ],
      api_key_sources: %i[bearer basic]
    )
    render_unauthorized unless @current_user
  end

  def current_user = @current_user
end
