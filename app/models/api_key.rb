class ApiKey < ApplicationRecord
  # Recording usage at most this often keeps editor heartbeats from writing on every request.
  USAGE_RESOLUTION = 1.hour

  belongs_to :user
  # Set on keys issued to an OAuth app through /api/v1/authenticated/api_keys.
  belongs_to :oauth_application, optional: true

  scope :personal, -> { where(oauth_application_id: nil) }

  validates :token, presence: true, uniqueness: true
  validates :name, presence: true, uniqueness: { scope: :user_id }

  before_validation :generate_token!, on: :create

  # Each app gets its own key for a user, so its use can be told apart and revoked.
  def self.issue_for!(user, application)
    user.api_keys.find_by(oauth_application: application) ||
      user.api_keys.create_or_find_by!(oauth_application: application) do |key|
        key.name = "#{application.name} (OAuth app #{application.id})"
      end
  rescue ActiveRecord::RecordInvalid
    # A concurrent first call created it and won the name uniqueness check.
    user.api_keys.find_by!(oauth_application: application)
  end

  def record_usage
    return unless oauth_application_id
    return if last_used_at && last_used_at > USAGE_RESOLUTION.ago

    used_at = Time.current
    self.class.where(id:).where("last_used_at IS NULL OR last_used_at <= ?", used_at - USAGE_RESOLUTION)
      .update_all(last_used_at: used_at)
  end

  private

  # WakaTime compatibility: vscode-wakatime expects a UUID v4 token.
  def generate_token!
    self.token ||= SecureRandom.uuid_v4
    self.name ||= "Hackatime key"
  end
end
