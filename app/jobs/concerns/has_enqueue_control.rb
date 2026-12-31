module HasEnqueueControl
  extend ActiveSupport::Concern
  include GoodJob::ActiveJobExtensions::Concurrency

  class_methods do
    def enqueue_limit(limit = 1)
      good_job_concurrency_rule(
        total_limit: limit,
        label: "enqueue_control_#{self.name.underscore}",
        apply_label: true
      )
    end
  end

  def perform(*args)
    super
  rescue GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError
    msg = "Concurrency limit exceeded for #{self.class.name}"
    msg += " with args: #{args.inspect}" if args.present?
    Rails.logger.info msg
  end
end
