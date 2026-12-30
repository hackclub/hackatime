namespace :heartbeats do
  desc "Rewrite stored heartbeat categories to their normalized form. Resumable; BATCH_SIZE and PAUSE (seconds) tune the pace."
  task normalize_categories: :environment do
    batch_size = Integer(ENV.fetch("BATCH_SIZE", "5000"))
    pause = Float(ENV.fetch("PAUSE", "0.5"))
    $stdout.sync = true

    Heartbeat.unnormalized_categories.each do |category|
      changed = soft_deleted = 0
      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      loop do
        result = Heartbeat.normalize_stored_category!(category, limit: batch_size)
        break if result[:changed].zero?

        changed += result[:changed]
        soft_deleted += result[:soft_deleted]
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
        puts format("%p: %d changed, %d soft-deleted, %.0fs", category, changed, soft_deleted, elapsed)
        sleep pause
      end
    end

    puts "Remaining unnormalized categories: #{Heartbeat.unnormalized_categories.inspect}"
  end
end
