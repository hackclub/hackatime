class DashboardRollup < ApplicationRecord
  DIMENSIONS = %w[total project project_details language editor operating_system category weekly_project activity_graph today_stats filter_options coding_rhythm].freeze
  TOTAL_DIMENSION = "total".freeze
  PROJECT_DETAILS_DIMENSION = "project_details".freeze
  ACTIVITY_GRAPH_DIMENSION = "activity_graph".freeze
  TODAY_STATS_DIMENSION = "today_stats".freeze
  FILTER_OPTIONS_DIMENSION = "filter_options".freeze
  CODING_RHYTHM_DIMENSION = "coding_rhythm".freeze
  REFRESH_LOCK_NAMESPACE = 20_261_227

  belongs_to :user

  validates :dimension, presence: true, inclusion: { in: DIMENSIONS }
  validates :total_seconds, numericality: { greater_than_or_equal_to: 0 }
  validates :bucket_value_present, inclusion: { in: [ true, false ] }
  validates :source_heartbeats_count, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  scope :for_dimension, ->(dimension) { where(dimension: dimension.to_s) }

  def total_dimension? = dimension == TOTAL_DIMENSION
  def bucket = bucket_value_present ? bucket_value : nil

  # Serialize refresh publishers without blocking heartbeat ingestion. Dirty
  # markers use a persistent per-user generation counter instead of a cache
  # boolean, so an update during a refresh cannot be erased by that refresh.
  def self.with_refresh_lock(user_id)
    connection_pool.with_connection do |connection|
      lock_args = "#{REFRESH_LOCK_NAMESPACE}, #{Integer(user_id)}"
      connection.execute("SELECT pg_advisory_lock(#{lock_args})")
      begin
        yield
      ensure
        connection.execute("SELECT pg_advisory_unlock(#{lock_args})")
      end
    end
  end

  def self.mark_dirty(user_id)
    User.where(id: user_id).update_all("dashboard_rollup_generation = dashboard_rollup_generation + 1")
  end

  def self.clear_dirty(user_id)
    generation = User.where(id: user_id).pick(:dashboard_rollup_generation)
    return unless generation

    where(user_id: user_id, dimension: TOTAL_DIMENSION).update_all(
      source_generation: generation,
      updated_at: Time.current
    )
  end

  def self.dirty?(user_id)
    generation = User.where(id: user_id).pick(:dashboard_rollup_generation).to_i
    source_generation = where(user_id: user_id, dimension: TOTAL_DIMENSION).pick(:source_generation)
    source_generation.nil? ? generation.positive? || where(user_id: user_id, dimension: TOTAL_DIMENSION).exists? : source_generation != generation
  end
end
