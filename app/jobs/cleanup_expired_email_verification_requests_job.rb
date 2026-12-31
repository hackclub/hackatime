class CleanupExpiredEmailVerificationRequestsJob < ApplicationJob
  queue_as :latency_10s

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_concurrency_rule(label: name, apply_label: true, total_limit: 1)

  def perform
    EmailVerificationRequest.expired.update_all(deleted_at: Time.current)
  end
end
