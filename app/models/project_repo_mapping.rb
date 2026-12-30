class ProjectRepoMapping < ApplicationRecord
  belongs_to :user
  belongs_to :repository, optional: true

  has_paper_trail

  validates :project_name, presence: true, uniqueness: { scope: :user_id }
  validates :repo_url, presence: true, if: :repo_url_required?
  validates :repo_url, format: {
    with: %r{\A(https?://[^/]+/[^/]+/[^/]+)\z},
    message: "must be a valid repository URL"
  }, if: :repo_url_required?
  validates :merged_into, comparison: { other_than: :project_name, message: "can't be the same project" }, allow_nil: true
  validate :repo_host_supported, if: :repo_url_required?
  validate :repo_url_exists, if: :repo_url_verification_required?

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :all_statuses, -> { unscoped.where(nil) }
  scope :merged, -> { where.not(merged_into: nil) }

  # { merged project name => name it is shown under }. Targets are never merged
  # themselves, so one lookup is always enough.
  def self.merges = merged.order(:project_name).pluck(:project_name, :merged_into).to_h

  after_commit :sync_repository, on: [ :create, :update ], if: -> { repo_url_required? && saved_change_to_repo_url? }

  def repo_url_required? = repo_url.present?
  def archive! = update_archive_status(Time.current)
  def unarchive! = update_archive_status(nil)
  def archived? = archived_at.present?

  # Shows this project, and anything already merged into it, as +target+.
  # Heartbeats keep the name they were recorded with, so this is reversible.
  def merge_into!(target)
    transaction do
      # Serialises concurrent merges, which could otherwise chain or loop.
      User.where(id: user_id).lock.pick(:id)
      target = user.project_repo_mappings.find_by(project_name: target)&.merged_into || target
      update!(merged_into: target)
      user.project_repo_mappings.where(merged_into: project_name).find_each { |child| child.update!(merged_into: target) }
    end
    refresh_project_stats
  end

  # Makes +names+ exactly the projects shown as this one.
  def replace_merged_projects!(names)
    transaction do
      # Locked before reading, so two saves cannot combine their selections.
      User.where(id: user_id).lock.pick(:id)
      user.project_repo_mappings.where(merged_into: project_name).where.not(project_name: names).find_each(&:unmerge!)
      (names - user.project_names_for(project_name)).each do |name|
        user.project_repo_mappings.find_or_create_by!(project_name: name).merge_into!(project_name)
      end
    end
  end

  def unmerge!
    update!(merged_into: nil)
    refresh_project_stats
  end

  private

  # Rollups hold the old project names, so drop them and read live until rebuilt.
  def refresh_project_stats
    DashboardRollup.where(user_id: user_id).delete_all
    DashboardRollupRefreshJob.schedule_for(user_id, wait: 0.seconds)
    true
  end

  def update_archive_status(archived_at)
    update!(archived_at: archived_at)
    DashboardRollupRefreshJob.schedule_for(user_id, wait: 0.seconds)
    true
  end

  def repo_host_supported
    host = RepoHost::ServiceFactory.host_for_url(repo_url)
    unless host && RepoHost::ServiceFactory.supported_hosts.include?(host)
      errors.add(:repo_url, "We only support GitHub repositories")
    end
  end

  def repo_url_verification_required?
    repo_url_required? && (new_record? || will_save_change_to_repo_url?)
  end

  def repo_url_exists
    return if errors[:repo_url].any?

    exists = RepoHost::ServiceFactory.for_url(user, repo_url).repository_exists?
    errors.add(:repo_url, "does not exist or is not accessible") if exists == false
  end

  def sync_repository
    repo = Repository.find_or_create_by_url(repo_url)
    update_column(:repository_id, repo.id)
    PullRepoCommitsJob.perform_later(user_id, repo.owner, repo.name)
    SyncRepoMetadataJob.perform_later(repo.id)
  end
end
