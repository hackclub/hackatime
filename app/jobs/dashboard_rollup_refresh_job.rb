class DashboardRollupRefreshJob < ApplicationJob
  queue_as :latency_5m

  # Retry only transient database failures; programming and validation errors must surface immediately.
  retry_on ActiveRecord::ConnectionFailed, ActiveRecord::ConnectionNotEstablished, ActiveRecord::Deadlocked, ActiveRecord::SerializationFailure,
    ActiveRecord::LockWaitTimeout, wait: :polynomially_longer, attempts: 5

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_control_concurrency_with(
    total_limit: 1, key: -> { "dashboard_rollup_refresh_job_#{arguments.first}" }
  )

  DEFAULT_WAIT = 2.minutes
  ENQUEUE_CACHE_KEY_PREFIX = "dashboard_rollup_refresh_enqueued".freeze

  def self.schedule_for(user_id, wait: DEFAULT_WAIT)
    DashboardRollup.mark_dirty(user_id)
    return unless Rails.cache.write(enqueue_cache_key(user_id), true, expires_in: wait + 1.minute, unless_exist: true)
    set(wait: wait).perform_later(user_id)
  end

  def self.enqueue_cache_key(user_id) = "#{ENQUEUE_CACHE_KEY_PREFIX}_#{user_id}"

  def perform(user_id)
    user = User.find_by(id: user_id)
    return unless user

    DashboardRollupRefreshService.new(user:).call
    refresh_succeeded = true
  ensure
    Rails.cache.delete(self.class.enqueue_cache_key(user_id))
    if refresh_succeeded && user && DashboardRollup.dirty?(user_id)
      self.class.schedule_for(user_id, wait: 0.seconds)
    end
  end
end
