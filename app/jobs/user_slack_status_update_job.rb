class UserSlackStatusUpdateJob < ApplicationJob
  queue_as :latency_10s

  include GoodJob::ActiveJobExtensions::Concurrency

  # Slack calls run one after another, so a slow run must not overlap the next.
  good_job_concurrency_rule(label: name, apply_label: true, total_limit: 1)

  BATCH_SIZE = 25
  ACTIVE_WINDOW = 5.minutes

  def perform
    # Heartbeats can carry a future time when someone's clock runs ahead.
    active_user_ids = Heartbeat.excluding_browser_time
      .where(time: ACTIVE_WINDOW.ago.to_f..Time.current.to_f).select(:user_id)

    User.where(uses_slack_status: true, id: active_user_ids).where.not(slack_access_token: nil)
      .find_each(batch_size: BATCH_SIZE) do |user|
        user.update_slack_status
      rescue => e
        report_error(e, message: "Failed to update Slack status for user #{user.slack_uid}")
      end
  end
end
