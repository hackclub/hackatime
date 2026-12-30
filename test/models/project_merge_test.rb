require "test_helper"

class ProjectMergeTest < ActiveSupport::TestCase
  setup do
    @user = create(:user)
    @start = 2.days.ago.noon.to_i
    beat "yerba-os", 0
    beat "Yerba OS", 60
    beat "yerba-os", 120
    beat "other", 1000
  end

  test "counts merged projects as one without rewriting heartbeats" do
    mapping("yerba-os").merge_into!("Yerba OS")

    assert_equal({ "Yerba OS" => 120, "other" => 0 }, merged.group(:project).duration_seconds)
    assert_equal [ "Yerba OS", "other" ], merged.distinct_values(:project).sort
    assert_equal 2, @user.heartbeats.where(project: "yerba-os").count
    assert_equal 120, @user.heartbeats.where(project: @user.project_names_for("Yerba OS")).duration_seconds
  end

  test "rollups and unmerge follow the merge" do
    mapping("yerba-os").merge_into!("Yerba OS")
    DashboardRollupRefreshService.new(user: @user).call
    assert_equal [ "Yerba OS", "other" ], project_rollups

    mapping("yerba-os").unmerge!
    DashboardRollupRefreshService.new(user: @user).call
    assert_equal [ "Yerba OS", "other", "yerba-os" ], project_rollups
  end

  test "flattens chains and rejects loops" do
    mapping("yerba-os").merge_into!("Yerba OS")
    mapping("Yerba OS").merge_into!("other")
    assert_equal({ "Yerba OS" => "other", "yerba-os" => "other" }, @user.project_repo_mappings.merges)

    assert_raises(ActiveRecord::RecordInvalid) { mapping("other").merge_into!("yerba-os") }
  end

  test "archiving the target hides merged time" do
    mapping("yerba-os").merge_into!("Yerba OS")
    mapping("Yerba OS").archive!

    assert_equal [ "other" ], @user.heartbeats_excluding_archived_projects.distinct_values(:project)
  end

  test "exclusion rules still match the recorded name after a merge" do
    mapping("yerba-os").merge_into!("Yerba OS")
    HeartbeatExclusion.create!(user: @user, kind: :project_deletion, project: "Yerba OS")

    assert_equal 2, merged.where(project: "Yerba OS").count
  end

  test "aggregates merged projects without loading heartbeats" do
    mapping("yerba-os").merge_into!("Yerba OS")
    loaded = []
    counter = ->(*, payload) { loaded << payload[:class_name] if payload[:class_name] == "Heartbeat" }

    ActiveSupport::Notifications.subscribed(counter, "instantiation.active_record") do
      @user.heartbeats_excluding_archived_projects.group(:project).duration_seconds
    end

    assert_empty loaded
  end

  test "a refresh overlapping a merge does not save the old names" do
    service = DashboardRollupRefreshService.new(user: @user)
    original = DashboardData::Snapshots.method(:project_details_snapshot)
    merged_midway = false
    # The lambda runs with the module as self, so look the mapping up here.
    source = mapping("yerba-os")
    merge_midway = lambda do |scope:|
      result = original.call(scope:)
      source.merge_into!("Yerba OS") unless merged_midway
      merged_midway = true
      result
    end

    # Minitest 6 ships without stub.
    DashboardData::Snapshots.define_singleton_method(:project_details_snapshot, &merge_midway)
    begin
      service.call
    ensure
      DashboardData::Snapshots.define_singleton_method(:project_details_snapshot, original)
    end

    assert_equal [ "Yerba OS", "other" ], project_rollups
  end

  test "Sailors' Log keeps reading recorded names after a merge" do
    mapping("yerba-os").merge_into!("Yerba OS")
    DashboardRollupRefreshService.new(user: @user).call

    durations = SailorsLogPollForChangesJob.new.send(:recorded_project_durations, @user)

    assert_equal({ "yerba-os" => 120, "Yerba OS" => 0, "other" => 0 }, durations)
  end

  test "Sailors' Log reads merged projects when there are no cached totals" do
    mapping("yerba-os").merge_into!("Yerba OS")
    mapping("Yerba OS").archive!

    durations = SailorsLogPollForChangesJob.new.send(:recorded_project_durations, @user)

    assert_equal({ "yerba-os" => 120 }, durations)
  end

  test "goals naming a merged project follow it" do
    mapping("yerba-os").merge_into!("Yerba OS")
    travel_to Time.at(@start + 3600) do
      goal = @user.goals.create!(period: "day", target_seconds: 3600, projects: [ "yerba-os" ])
      assert_equal 120, ProgrammingGoalsProgressService.new(user: @user, goals: [ goal ]).call.first[:tracked_seconds]
    end
  end

  private

  def beat(project, offset)
    create(:heartbeat, user: @user, project:, category: "coding", time: @start + offset, source_type: :test_entry)
  end

  def mapping(name) = @user.project_repo_mappings.find_or_create_by!(project_name: name)
  def merged = @user.heartbeats_with_merged_projects
  def project_rollups = DashboardRollup.where(user: @user, dimension: DashboardRollup::PROJECT_DETAILS_DIMENSION).pluck(:bucket_value).sort
end
