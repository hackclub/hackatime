require "test_helper"

class OauthApiKeysScopeNoticeJobTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  test "emails each owner once about all of their apps that will lose API key access" do
    travel_to Time.utc(2027, 1, 2, 12)
    ends_at = Time.utc(2027, 1, 31)
    owner = create(:user, timezone: "America/New_York")
    create(:email_address, user: owner, email: "owner@example.com")
    first = create_app(owner, "Sinerider", legacy_api_keys_access_until: ends_at)
    second = create_app(owner, "Dashboard", legacy_api_keys_access_until: ends_at)
    approved = create_app(owner, "Approved", legacy_api_keys_access_until: ends_at, scopes: "profile api_keys")
    unused = create(:oauth_application, owner:, name: "Unused", legacy_api_keys_access_until: ends_at)
    created_after = create_app(owner, "Brand new")

    mail_jobs = GoodJob::Job.where(job_class: "ActionMailer::MailDeliveryJob")
    assert_difference -> { mail_jobs.count }, 1 do
      OauthApiKeysScopeNoticeJob.perform_now
    end
    assert_emails 1 do
      ActiveJob::Base.execute(mail_jobs.order(:created_at).last.serialized_params)
    end

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "owner@example.com" ], mail.to
    assert_equal "Your Hackatime OAuth apps will lose API key access on 30 January 2027", mail.subject
    body = mail.text_part.body.decoded
    assert_includes body, "until 30 January 2027 at 19:00 EST"
    assert_includes body, "- #{first.name}"
    assert_includes body, "- #{second.name}"
    [ approved, unused, created_after ].each { |app| assert_not_includes body, app.name }

    assert_no_difference -> { mail_jobs.count } do
      OauthApiKeysScopeNoticeJob.perform_now
    end
  end

  test "sends the final reminder once, only in the week before access ends" do
    owner = create(:user)
    create(:email_address, user: owner, email: "owner@example.com")
    first_noticed = create_app(owner, "Sinerider", legacy_api_keys_access_until: Time.utc(2027, 1, 31),
      api_keys_scope_notice_sent_at: Time.utc(2027, 1, 2))
    mail_jobs = GoodJob::Job.where(job_class: "ActionMailer::MailDeliveryJob")

    travel_to Time.utc(2027, 1, 23, 9) do
      assert_no_difference -> { mail_jobs.count } do
        OauthApiKeysScopeNoticeJob.perform_now(final: true)
      end
    end

    travel_to Time.utc(2027, 1, 24, 9) do
      assert_difference -> { mail_jobs.count }, 1 do
        OauthApiKeysScopeNoticeJob.perform_now(final: true)
      end
      assert_emails 1 do
        ActiveJob::Base.execute(mail_jobs.order(:created_at).last.serialized_params)
      end
      mail = ActionMailer::Base.deliveries.last
      assert_equal "Reminder: Your Hackatime OAuth app will lose API key access on 31 January 2027", mail.subject
      assert_includes mail.text_part.body.decoded, "- #{first_noticed.name}"
    end

    travel_to Time.utc(2027, 1, 25, 9) do
      assert_no_difference -> { mail_jobs.count } do
        OauthApiKeysScopeNoticeJob.perform_now(final: true)
      end
    end
  end

  private

  def create_app(owner, name, scopes: "profile", **attributes)
    create(:oauth_application, owner:, name:, scopes:, **attributes).tap do |application|
      create(:oauth_access_token, application:)
    end
  end
end
