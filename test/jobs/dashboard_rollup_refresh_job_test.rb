require "test_helper"

class DashboardRollupRefreshJobTest < ActiveJob::TestCase
  include ActiveJob::TestHelper

  setup do
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Rails.cache.clear
    @original_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
  end

  teardown do
    clear_enqueued_jobs
    Rails.cache.clear
    Rails.cache = @original_cache
    ActiveJob::Base.queue_adapter = @original_queue_adapter
  end

  test "re-enqueues when a heartbeat marks rollups dirty during refresh completion" do
    user = create(:user)
    Rails.cache.write(DashboardRollupRefreshJob.enqueue_cache_key(user.id), true)

    refresh = Object.new
    refresh.define_singleton_method(:call) do
      # Simulate the refresh publishing its snapshot, followed by a heartbeat
      # commit whose after_commit callback runs before the job exits.
      DashboardRollup.clear_dirty(user.id)
      DashboardRollup.mark_dirty(user.id)
    end

    with_refresh_service(refresh) do
      assert_enqueued_with(job: DashboardRollupRefreshJob, args: [ user.id ]) do
        DashboardRollupRefreshJob.perform_now(user.id)
      end
    end

    assert DashboardRollup.dirty?(user.id)
    assert Rails.cache.exist?(DashboardRollupRefreshJob.enqueue_cache_key(user.id))
  end

  test "does not enqueue another refresh when the snapshot finishes cleanly" do
    user = create(:user)
    Rails.cache.write(DashboardRollupRefreshJob.enqueue_cache_key(user.id), true)

    refresh = Object.new
    refresh.define_singleton_method(:call) { DashboardRollup.clear_dirty(user.id) }

    with_refresh_service(refresh) do
      assert_no_enqueued_jobs only: DashboardRollupRefreshJob do
        DashboardRollupRefreshJob.perform_now(user.id)
      end
    end

    assert_not DashboardRollup.dirty?(user.id)
    assert_not Rails.cache.exist?(DashboardRollupRefreshJob.enqueue_cache_key(user.id))
  end

  test "retries a failed snapshot refresh and leaves its generation dirty" do
    user = create(:user)
    DashboardRollup.mark_dirty(user.id)
    Rails.cache.write(DashboardRollupRefreshJob.enqueue_cache_key(user.id), true)

    refresh = Object.new
    refresh.define_singleton_method(:call) { raise ActiveRecord::Deadlocked, "simulated transient refresh failure" }

    with_refresh_service(refresh) do
      assert_enqueued_with(job: DashboardRollupRefreshJob, args: [ user.id ]) do
        DashboardRollupRefreshJob.perform_now(user.id)
      end
    end

    assert DashboardRollup.dirty?(user.id)
    assert_not Rails.cache.exist?(DashboardRollupRefreshJob.enqueue_cache_key(user.id))
  end

  test "retries database connection failures" do
    user = create(:user)
    DashboardRollup.mark_dirty(user.id)
    Rails.cache.write(DashboardRollupRefreshJob.enqueue_cache_key(user.id), true)

    refresh = Object.new
    refresh.define_singleton_method(:call) { raise ActiveRecord::ConnectionNotEstablished, "simulated lost connection" }

    with_refresh_service(refresh) do
      assert_enqueued_with(job: DashboardRollupRefreshJob, args: [ user.id ]) do
        DashboardRollupRefreshJob.perform_now(user.id)
      end
    end

    assert DashboardRollup.dirty?(user.id)
    assert_not Rails.cache.exist?(DashboardRollupRefreshJob.enqueue_cache_key(user.id))
  end
  test "does not retry unexpected refresh failures" do
    user = create(:user)
    DashboardRollup.mark_dirty(user.id)
    Rails.cache.write(DashboardRollupRefreshJob.enqueue_cache_key(user.id), true)

    refresh = Object.new
    refresh.define_singleton_method(:call) { raise "simulated permanent refresh failure" }

    with_refresh_service(refresh) do
      assert_raises(RuntimeError) do
        DashboardRollupRefreshJob.perform_now(user.id)
      end
      assert_no_enqueued_jobs only: DashboardRollupRefreshJob
    end

    assert DashboardRollup.dirty?(user.id)
    assert_not Rails.cache.exist?(DashboardRollupRefreshJob.enqueue_cache_key(user.id))
  end
  private

  def with_refresh_service(service)
    original_new = DashboardRollupRefreshService.method(:new)
    DashboardRollupRefreshService.define_singleton_method(:new) { |user:| service }
    yield
  ensure
    DashboardRollupRefreshService.define_singleton_method(:new, original_new)
  end
end
