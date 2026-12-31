class SignInToken < ApplicationRecord
  belongs_to :user

  self.ignored_columns += %w[return_data] # unused

  enum :auth_type, { email: 0 }

  validates :token, presence: true, uniqueness: true
  validates :auth_type, :expires_at, presence: true

  before_validation :generate_token, on: :create
  before_validation :set_expiration, on: :create

  scope :usable, -> { where(used_at: nil).where("expires_at > ?", Time.current) }

  def mark_used! = update!(used_at: Time.current)

  private

  def generate_token = self.token ||= SecureRandom.urlsafe_base64(32)
  def set_expiration = self.expires_at ||= 30.minutes.from_now
end
