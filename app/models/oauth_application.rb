class OauthApplication < Doorkeeper::Application
  ADMIN_SCOPE = "admin"
  API_KEYS_SCOPE = "api_keys"
  # Only staff can add these to an app.
  STAFF_SCOPES = [ ADMIN_SCOPE, API_KEYS_SCOPE ].freeze

  belongs_to :owner, polymorphic: true, optional: true
  # Without this, api_keys.delete_all would turn them into the users' own keys.
  has_many :api_keys, dependent: :delete_all

  # A user who removes an app also loses the API key it was issued.
  def self.revoke_tokens_and_grants_for(id, resource_owner)
    transaction do
      super
      ApiKey.where(oauth_application_id: id, user_id: resource_owner.id).delete_all
    end
  end

  scope :verified, -> { where(verified: true) }
  scope :unverified, -> { where(verified: false) }

  validate :locked_name, on: :update
  validate :admin_scope_requires_confidential

  # Update as admin, bypassing the locked-name validation on verified apps.
  def admin_update(attrs) = with_admin_override { update(attrs) }
  def admin_update!(attrs) = with_admin_override { update!(attrs) }

  def admin_scope? = scopes.to_a.include?(ADMIN_SCOPE)
  def api_keys_scope? = scopes.to_a.include?(API_KEYS_SCOPE)

  # Apps created before the api_keys scope existed can read API keys without it
  # until then. Apps only their owner had authorized keep that for the owner alone.
  def legacy_api_keys_access?(token)
    return false unless legacy_api_keys_access_until&.future?

    !legacy_api_keys_owner_only? || (owner_type == "User" && owner_id == token.resource_owner_id)
  end

  private

  def with_admin_override
    previous, @admin_override = @admin_override, true
    yield
  ensure
    @admin_override = previous
  end

  def locked_name
    return if @admin_override
    return unless verified? && name_changed?
    errors.add(:name, "cannot be changed for verified apps")
  end

  def admin_scope_requires_confidential
    errors.add(:scopes, "admin scope requires a confidential application") if admin_scope? && !confidential?
  end
end
