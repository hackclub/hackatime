class DashboardRollupRefreshJob < ApplicationJob
  queue_as :latency_5m

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_concurrency_rule(
    total_limit: 1,
    label: -> { "dashboard_rollup_refresh_job_#{arguments.first}" },
    apply_label: true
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
  ensure
    Rails.cache.delete(self.class.enqueue_cache_key(user_id))
  end
end
