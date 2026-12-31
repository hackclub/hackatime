class HeartbeatImportJob < ApplicationJob
  queue_as :default

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_concurrency_rule(
    total_limit: 1,
    label: -> { "heartbeat_import_job_#{arguments.first}" },
    apply_label: true
  )

  def perform(import_run_id, file_path)
    HeartbeatImportRunner.run_import(import_run_id:, file_path:)
  end
end
