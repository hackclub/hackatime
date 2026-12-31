class OauthApplicationMailerPreview < ActionMailer::Preview
  def api_keys_scope_notice = notice(final: false)
  def api_keys_scope_final_notice = notice(final: true)

  private

  def notice(final:)
    user = User.first || User.new(username: "preview_user", timezone: "UTC")
    ends_at = Time.utc(2027, 1, 31)
    applications = [
      OauthApplication.new(name: "Sinerider", legacy_api_keys_access_until: ends_at),
      OauthApplication.new(name: "Billy's dashboard", legacy_api_keys_access_until: ends_at)
    ]

    OauthApplicationMailer.api_keys_scope_notice(user, applications, recipient_email: "owner@example.com", final:)
  end
end
