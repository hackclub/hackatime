# The first notice is run by hand after deploy. The final notice runs daily on
# cron and only picks up apps whose access ends within a week. Each app is only
# ever included in one email of each kind.
class OauthApiKeysScopeNoticeJob < ApplicationJob
  include GoodJob::ActiveJobExtensions::Concurrency

  queue_as :literally_whenever
  good_job_concurrency_rule(label: name, apply_label: true, total_limit: 1)

  def perform(final: false)
    sent_column = final ? :api_keys_scope_final_notice_sent_at : :api_keys_scope_notice_sent_at
    access_ends = final ? (Time.current..1.week.from_now) : (Time.current..)

    # Apps without live tokens can't be reading API keys, so their owners aren't told.
    OauthApplication.where(owner_type: "User", sent_column => nil)
      .where(legacy_api_keys_access_until: access_ends)
      .where(id: Doorkeeper::AccessToken.where(revoked_at: nil).select(:application_id))
      .includes(:owner).reject(&:api_keys_scope?).group_by(&:owner).each do |user, applications|
        recipient_email = user.email_addresses.order(:id).pick(:email)
        next if recipient_email.blank?

        # Marking the apps and enqueueing the mail commit together, and the mail
        # delivery job retries on its own, so a retry of this job never resends.
        OauthApplication.transaction do
          OauthApplication.where(id: applications.map(&:id)).update_all(sent_column => Time.current)
          OauthApplicationMailer.api_keys_scope_notice(user, applications, recipient_email:, final:).deliver_later
        end
      end
  end
end
