class OauthApplication < Doorkeeper::Application
  ADMIN_SCOPE = "admin"
  API_KEYS_SCOPE = "api_keys"
  # Only staff can add these to an app.
  STAFF_SCOPES = [ ADMIN_SCOPE, API_KEYS_SCOPE ].freeze

  belongs_to :owner, polymorphic: true, optional: true

  scope :verified, -> { where(verified: true) }
  scope :unverified, -> { where(verified: false) }

  validate :locked_name, on: :update
  validate :admin_scope_requires_confidential

  # Update as admin, bypassing the locked-name validation on verified apps.
  def admin_update(attrs) = with_admin_override { update(attrs) }
  def admin_update!(attrs) = with_admin_override { update!(attrs) }

  def admin_scope? = scopes.to_a.include?(ADMIN_SCOPE)
  def api_keys_scope? = scopes.to_a.include?(API_KEYS_SCOPE)

  # Owners were told about the api_keys scope from this point, so tokens issued
  # after it get no grace period unless staff have approved the app.
  API_KEYS_SCOPE_ANNOUNCED_AT = Time.utc(2026, 12, 28, 13, 40)

  # Apps created before the api_keys scope existed can read API keys with an
  # older token until their access ends. Approved apps can use newer tokens too,
  # so they keep working while their clients start requesting the scope.
  def legacy_api_keys_access?(token)
    return false unless legacy_api_keys_access_until&.future?

    api_keys_scope? || token.created_at < API_KEYS_SCOPE_ANNOUNCED_AT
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
