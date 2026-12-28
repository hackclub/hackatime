class OauthApplicationMailer < ApplicationMailer
  def api_keys_scope_notice(user, applications, recipient_email:, final: false)
    @user = user
    @final = final
    @zone = ActiveSupport::TimeZone[user.timezone] || Time.find_zone!("UTC")
    @applications = applications.sort_by(&:name)
    @ends_at = @applications.map(&:legacy_api_keys_access_until).min.in_time_zone(@zone)

    subject = "Your Hackatime OAuth #{"app".pluralize(@applications.size)} will lose API key access on #{@ends_at.strftime("%-d %B %Y")}"
    mail(to: recipient_email, subject: final ? "Reminder: #{subject}" : subject)
  end
end
