require "test_helper"
require "timeout"

class DashboardRollupTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Rails.cache.clear
  end

  teardown do
    Rails.cache.clear
    Rails.cache = @original_cache
  end

  test "heartbeat changes can advance the generation while a refresh holds its publisher lock" do
    user = create(:user)
    initial_generation = user.dashboard_rollup_generation
    started = Queue.new
    finished = Queue.new
    worker = nil

    DashboardRollup.with_refresh_lock(user.id) do
      worker = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          started << true
          DashboardRollup.mark_dirty(user.id)
          finished << true
        end
      end

      started.pop
      Timeout.timeout(1) { finished.pop }
      assert_equal initial_generation + 1, user.reload.dashboard_rollup_generation
    end

    worker.join
    assert DashboardRollup.dirty?(user.id)
  ensure
    worker&.kill if worker&.alive?
    worker&.join
    user&.destroy!
  end

  test "serializes concurrent refresh publishers for the same user" do
    user = create(:user)
    attempted = Queue.new
    entered = Queue.new
    release = Queue.new
    mutex = Mutex.new
    active = 0
    max_active = 0
    threads = 2.times.map do
      Thread.new do
        attempted << true
        DashboardRollup.with_refresh_lock(user.id) do
          mutex.synchronize do
            active += 1
            max_active = [ max_active, active ].max
          end
          entered << true
          release.pop
          mutex.synchronize { active -= 1 }
        end
      end
    end

    2.times { Timeout.timeout(2) { attempted.pop } }
    Timeout.timeout(2) { entered.pop }
    sleep 0.05
    assert_equal 1, mutex.synchronize { active }

    release << true
    Timeout.timeout(2) { entered.pop }
    release << true
    threads.each { |thread| Timeout.timeout(2) { thread.join } }
    assert_equal 1, max_active
  ensure
    2.times { release << true } if release
    threads&.each do |thread|
      thread.kill if thread.alive?
      thread.join
    end
    user&.destroy!
  end
end
