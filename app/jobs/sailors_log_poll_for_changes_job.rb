class SailorsLogPollForChangesJob < ApplicationJob
  queue_as :latency_10s

  include GoodJob::ActiveJobExtensions::Concurrency

  good_job_control_concurrency_with(
    total_limit: 1, key: -> { "sailors_log_poll_for_changes_job" }
  )

  IGNORED_PROJECTS = [ "<<LAST_PROJECT>>", "Unknown" ].freeze

  def perform
    cutoff = 10.minutes.ago
    users_who_coded = Heartbeat.with_valid_timestamps
      .where(
        "time >= :coding_cutoff OR (source_type = :direct_entry AND created_at >= :arrival_cutoff " \
        "AND id >= :arrival_floor)",
        coding_cutoff: cutoff.to_f,
        direct_entry: Heartbeat.source_types.fetch("direct_entry"),
        arrival_cutoff: cutoff,
        arrival_floor: arrival_floor(cutoff)
      )
      .distinct
      .pluck(:user_id)
    slack_uids = User.where(id: users_who_coded).pluck(:slack_uid)

    new_notifs = SailorsLog.includes(:user, :notification_preferences)
                           .where(notification_preferences: { enabled: true })
                           .where(slack_uid: slack_uids)
                           .flat_map { |sl| update_sailors_log(sl) }

    notifs_to_send = SailorsLogSlackNotification.insert_all(new_notifs)
    notif_ids = notifs_to_send.result.to_a.map { |r| r["id"] }
    SailorsLogSlackNotification.where(id: notif_ids).map(&:notify_user!)
  end

  private

  # Ids follow arrival order (in production, never more than a couple of seconds apart), so heartbeats received
  # since the cutoff have ids above the newest one received a minute before it. Scanning the primary key backwards
  # finds that id without an index on created_at, and passing it as a value lets the planner use the primary key.
  def arrival_floor(cutoff)
    Heartbeat.with_excluded.with_deleted.where(created_at: ...(cutoff - 1.minute)).order(id: :desc).pick(:id) || 0
  end

  def update_sailors_log(sailors_log)
    return [] if sailors_log.user.active_heartbeat_import_run?

    project_durations = recorded_project_durations(sailors_log.user)

    if project_durations.empty?
      DashboardRollupRefreshJob.schedule_for(sailors_log.user.id, wait: 0.seconds)
      return []
    end

    project_updates = []
    project_durations.each do |k, v|
      next if ignored_project?(k)
      old_duration = sailors_log.projects_summary[k] || 0
      next unless old_duration / 3600 < v / 3600
      sailors_log.projects_summary[k] = v
      project_updates << { project: k, duration: v }
    end

    notifications = []
    if sailors_log.changed?
      sailors_log.notification_preferences.each do |np|
        project_updates.each do |pu|
          next if ignored_project?(pu[:project])
          notifications << {
            slack_uid: sailors_log.user.slack_uid, slack_channel_id: np.slack_channel_id,
            project_name: pu[:project], project_duration: pu[:duration]
          }
        end
      end
      sailors_log.save!
    end

    notifications
  end

  # Rollups count merged projects together, which would announce a milestone
  # nobody coded. Only the projects in a merge are read again by recorded name,
  # so a poll does not scan the user's whole history.
  def recorded_project_durations(user)
    merges = current_merges(user)
    cached = DashboardRollup.where(user_id: user.id, dimension: "project", bucket_value_present: true)
                            .pluck(:bucket_value, :total_seconds).to_h
    # A merge between the two reads could leave combined totals in +cached+, so
    # skip this poll.
    return {} unless current_merges(user) == merges
    return cached if merges.empty?

    merged_names = merges.keys | merges.values
    archived = user.project_repo_mappings.archived.pluck(:project_name)
    recorded = user.heartbeats.where(project: merged_names - archived).group(:project).duration_seconds
    cached.except(*merged_names).merge(recorded)
  end

  def current_merges(user) = ProjectRepoMapping.uncached { user.project_repo_mappings.merges }

  def ignored_project?(project) = project.blank? || IGNORED_PROJECTS.include?(project)
end
