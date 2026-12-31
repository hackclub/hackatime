class SessionsController < ApplicationController
  MISSING_EMAIL_ALERT = "Please enter an email address."

  def hca_new
    session[:return_data] = build_return_data(params[:continue]) if params[:continue].present?
    Rails.logger.info("Sessions return data: #{session[:return_data]}")
    redirect_uri = url_for(action: :hca_create, only_path: false)
    oauth_nonce = SecureRandom.hex(24)
    session[:hca_oauth_state_nonce] = oauth_nonce

    # Linking an account: offer its email to HCA so the user lands on the matching identity.
    login_hint = current_user.email_addresses.order(:id).pick(:email) if linking_hca_identity?

    redirect_to User.hca_authorize_url(redirect_uri, state: oauth_nonce, login_hint:),
      host: "https://auth.hackclub.com",
      allow_other_host: "https://auth.hackclub.com"
  end

  def hca_create
    return if handle_oauth_error("HCA", redirect_path: hca_failure_path, alert_label: "Hack Club Auth")

    unless valid_oauth_state?(provider: "HCA", session_key: :hca_oauth_state_nonce, received_nonce: params[:state])
      return redirect_to(hca_failure_path, alert: "This sign-in attempt is no longer valid. Please try signing in again.")
    end

    redirect_uri = url_for(action: :hca_create, only_path: false)
    return link_hca_identity(redirect_uri) if linking_hca_identity?

    @user = User.from_hca_code(params[:code], redirect_uri, client_ip)

    if @user&.persisted?
      # hca_new saved the destination in the session, so it must outlive the
      # reset that prevents session fixation. Only HCA creates accounts, so
      # only HCA sends new ones to setup, and its accounts are always linked.
      preserved_return_data = session[:return_data]
      reset_session
      session[:user_id] = @user.id
      session[:return_data] = preserved_return_data if preserved_return_data
      notice = "Successfully signed in with Hack Club Auth! Welcome!"

      if @user.previously_new_record?
        redirect_to setup_path, notice: notice
      elsif session[:return_data]&.dig("url").present?
        redirect_to session[:return_data].delete("url"), notice: notice
      else
        redirect_to root_path, notice: notice
      end
    else
      redirect_to root_path, alert: "Failed to authenticate with Hack Club Auth!"
    end
  rescue OauthAuthentication::HCAIdentityConflictError => e
    report_error(e, message: "HCA sign-in refused: #{e.message}")
    redirect_to root_path, alert: "This Hack Club account's email or Slack is already on a Hackatime account that uses a different Hack Club account. Sign in with that one, or ask us for help."
  rescue HTTP::Error, JSON::ParserError => e
    report_error(e, message: "HCA sign-in failed")
    redirect_to hca_failure_path, alert: "Hack Club Auth sign-in failed. Please try again."
  end

  def slack_new
    redirect_uri = url_for(action: :slack_create, only_path: false)
    oauth_nonce = SecureRandom.hex(24)
    session[:slack_oauth_state_nonce] = oauth_nonce
    state_payload = {
      token: oauth_nonce,
      close_window: params[:close_window].present?,
      continue: params[:continue]
    }.to_json

    Rails.logger.info "Starting Slack OAuth flow with redirect URI: #{redirect_uri}"
    redirect_to User.slack_authorize_url(redirect_uri, state: state_payload),
                host: "https://slack.com",
                allow_other_host: "https://slack.com"
  end

  def slack_create
    return if handle_oauth_error("Slack", redirect_path: root_path, alert_label: "Slack")

    redirect_uri = url_for(action: :slack_create, only_path: false)
    slack_state = parse_slack_state(params[:state])
    unless valid_oauth_state?(provider: "Slack", session_key: :slack_oauth_state_nonce, received_nonce: slack_state&.dig("token"))
      return redirect_to(root_path, alert: "Failed to authenticate with Slack")
    end

    @user = User.from_slack_code(params[:code], redirect_uri, client_ip)

    if @user&.persisted?
      start_legacy_session(@user)
      # Slack carries the destination in the OAuth state, not the session.
      continue_url = safe_return_url(slack_state&.dig("continue").presence)

      # Sign-in from a popup (added for Athena Awards) closes it instead.
      if slack_state&.dig("close_window")
        redirect_to close_window_path
      else
        redirect_after_legacy_sign_in(@user, continue_url, notice: "Successfully signed in with Slack! Welcome!")
      end
    else
      report_message("Failed to create/update user from Slack data")
      redirect_to root_path, alert: "Failed to sign in with Slack"
    end
  rescue OauthAuthentication::SlackAccountNotFoundError
    redirect_to root_path, alert: "No Hackatime account uses that Slack account. Sign in with Hack Club to create one."
  end

  def close_window = render(inertia: "Auth/CloseWindow", layout: "inertia")

  def github_new
    return unless require_signed_in!("Please sign in first to link your GitHub account")

    redirect_uri = url_for(action: :github_create, only_path: false)
    oauth_nonce = SecureRandom.hex(24)
    session[:github_oauth_state_nonce] = oauth_nonce
    Rails.logger.info "Starting GitHub OAuth flow with redirect URI: #{redirect_uri}"
    redirect_to User.github_authorize_url(redirect_uri, state: oauth_nonce),
                allow_other_host: "https://github.com"
  end

  def github_create
    return unless require_signed_in!("Please sign in first to link your GitHub account")
    return if handle_oauth_error("GitHub", redirect_path: my_settings_path, alert_label: "GitHub")

    redirect_uri = url_for(action: :github_create, only_path: false)

    unless valid_oauth_state?(provider: "GitHub", session_key: :github_oauth_state_nonce, received_nonce: params[:state])
      return redirect_to(my_settings_path, alert: "This GitHub linking attempt is no longer valid. Please try connecting GitHub again.")
    end

    @user = User.from_github_code(params[:code], redirect_uri, current_user)

    if @user&.persisted?
      redirect_to my_settings_path, notice: "Successfully linked GitHub account!"
    else
      report_message("Failed to link GitHub account")
      redirect_to my_settings_path, alert: "Failed to link GitHub account"
    end
  end

  def github_unlink
    return unless require_signed_in!("Please sign in first")

    current_user.update!(github_access_token: nil, github_uid: nil, github_username: nil)
    Rails.logger.info "GitHub account unlinked for User ##{current_user.id}"
    redirect_to my_settings_path, notice: "GitHub account unlinked successfully"
  end

  def email
    email = params[:email].to_s.downcase
    redirect_path = params[:redirect_to] == "signin" ? signin_path(sign_in_email: true) : root_path(sign_in_email: true)
    return redirect_to(redirect_path, alert: MISSING_EMAIL_ALERT) if email.blank?

    continue_param = params[:continue]

    if Rails.env.production?
      HandleEmailSigninJob.perform_later(email, continue_param)
    elsif (token = HandleEmailSigninJob.perform_now(email, continue_param))
      public_url = ENV["PUBLIC_URL"].presence || root_url
      session[:dev_magic_link] = URI.join(public_url, auth_token_path(token)).to_s
    end

    # The same answer whether or not the email has an account, so it can't be used to look emails up.
    redirect_to redirect_path, notice: "If that email has a Hackatime account, we've sent it a sign-in link!"
  end

  def add_email
    return unless require_signed_in!("Please sign in first to add an email")

    email = params[:email].to_s.downcase
    return redirect_to(my_settings_path, alert: MISSING_EMAIL_ALERT) if email.blank?

    conflict =
      ("#{email} is already linked to an account." if EmailAddress.exists?(email: email)) ||
      ("#{email} already has a pending verification — check your inbox, or use \"Resend\" to get a new link." if EmailVerificationRequest.kept.exists?(email: email))
    return redirect_to(my_settings_path, alert: conflict) if conflict

    verification_request = current_user.email_verification_requests.create!(email: email)
    deliver_verification_email(verification_request)

    redirect_to my_settings_path, notice: "Verification email sent — check #{email} to confirm it."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to my_settings_path, alert: "Couldn't add #{email}: #{e.record.errors.full_messages.join(', ')}."
  end

  def resend_email_verification
    return unless require_signed_in!("Please sign in first to resend a verification email.")

    email = params[:email].to_s.downcase
    verification_request = current_user.email_verification_requests.kept.find_by(email: email)

    unless verification_request
      redirect_to my_settings_path, alert: "There's no pending verification for #{email}. Try adding the email again."
      return
    end

    unless verification_request.resend_available?
      cooldown_minutes = (verification_request.resend_cooldown_seconds / 60.0).ceil
      redirect_to my_settings_path,
                  alert: "We just sent a verification email — you can resend it in #{cooldown_minutes} minute#{'s' unless cooldown_minutes == 1}."
      return
    end

    verification_request.refresh_for_resend!

    deliver_verification_email(verification_request)

    redirect_to my_settings_path, notice: "Verification email resent — check #{email} to confirm it."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to my_settings_path, alert: "Couldn't resend the verification email: #{e.record.errors.full_messages.join(', ')}."
  end

  def unlink_email
    return unless require_signed_in!("Please sign in first to unlink an email")

    email = params[:email].to_s.downcase
    return redirect_to(my_settings_path, alert: MISSING_EMAIL_ALERT) if email.blank?

    email_record = current_user.email_addresses.find_by(email: email)

    unless email_record
      pending_request = current_user.email_verification_requests.kept.find_by(email: email)
      return redirect_to(my_settings_path, alert: "#{email} isn't linked to your account.") unless pending_request

      pending_request.soft_delete!
      return redirect_to(my_settings_path, notice: "Removed the pending verification for #{email}.")
    end

    unless current_user.can_delete_email_address?(email_record)
      return redirect_to(my_settings_path, alert: "You can only unlink emails that are used for signing in.")
    end

    email_verification_request = current_user.email_verification_requests.find_by(email: email)

    email_record.destroy!
    email_verification_request&.soft_delete!

    redirect_to my_settings_path, notice: "Unlinked #{email} from your account."
  rescue ActiveRecord::RecordNotDestroyed => e
    redirect_to my_settings_path, alert: "Couldn't unlink #{email}: #{e.record.errors.full_messages.join(', ')}."
  end

  def token
    verification_request = EmailVerificationRequest.valid.find_by(token: params[:token])

    if verification_request
      verification_request.verify!
      redirect_to my_settings_path, notice: "Successfully verified your email address!"
      return
    end

    valid_token = SignInToken.usable.find_by(token: params[:token])

    if valid_token
      valid_token.mark_used!
      start_legacy_session(valid_token.user)
      # The token carries the destination. It is also saved for the setup
      # page's return button, kept from when email sign-in created accounts.
      continue_url = safe_return_url(valid_token.continue_param)
      session[:return_data] = build_return_data(continue_url)
      redirect_after_legacy_sign_in(valid_token.user, continue_url, notice: "Successfully signed in!")
    else
      redirect_to root_path, alert: "Invalid or expired link"
    end
  end

  def impersonate
    return unless require_admin!(alert: "You are not authorized to impersonate users")

    user = User.find_by(id: params[:id])
    return redirect_to(root_path, alert: "who?") unless user

    return redirect_to(root_path, alert: "nice try, you cant do that") unless current_user.can_impersonate?(user)

    session[:impersonater_user_id] ||= current_user.id
    session[:user_id] = user.id
    redirect_to root_path, notice: "Impersonating #{user.display_name}"
  end

  def stop_impersonating
    session[:user_id] = session[:impersonater_user_id]
    session[:impersonater_user_id] = nil
    redirect_to root_path, notice: "Stopped impersonating"
  end

  def destroy
    reset_session
    redirect_to root_path, notice: "Signed out!"
  end

  private

  def client_ip = request.headers["CF-Connecting-IP"].presence || request.remote_ip

  # Slack and email sign-in only reach existing accounts, which may predate HCA.
  # The session is reset to prevent session fixation, and an account with no
  # HCA identity is asked to link one (InertiaController#require_hca_link).
  def start_legacy_session(user)
    reset_session
    session[:user_id] = user.id
    session[:hca_link_prompt] = true if user.hca_id.nil?
  end

  def redirect_after_legacy_sign_in(user, continue_url, notice:)
    if user.hca_id.nil?
      redirect_to hca_link_prompt_path(continue: continue_url), notice: notice
    elsif continue_url.present?
      redirect_to continue_url, notice: notice # codeql[rb/url-redirection]
    else
      redirect_to root_path, notice: notice
    end
  end

  def deliver_verification_email(verification_request)
    mailer = EmailVerificationMailer.verify_email(verification_request)
    Rails.env.production? ? mailer.deliver_later : mailer.deliver_now
  end

  # A signed-in account with no HCA identity gains one instead of signing in again.
  def linking_hca_identity? = current_user.present? && current_user.hca_id.nil?

  # A failed link goes back to where the account was heading, so a retry from
  # the link page (InertiaController#require_hca_link) still ends up there.
  def hca_failure_path
    return root_path unless linking_hca_identity?

    session.dig(:return_data, "url") || root_path
  end

  def link_hca_identity(redirect_uri)
    if session[:impersonater_user_id].present?
      return redirect_to(root_path, alert: "You can't link a Hack Club account while impersonating someone.")
    end

    access_token, hca_data = User.hca_identity_from_code(params[:code], redirect_uri)
    return redirect_to(hca_failure_path, alert: "Failed to authenticate with Hack Club Auth!") if hca_data.nil?

    current_user.link_hca_identity!(access_token, hca_data, ip_address: client_ip)
    redirect_to session[:return_data]&.delete("url") || root_path,
      notice: "Hack Club account linked! Use it to sign in from now on."
  rescue OauthAuthentication::HCAIdentityConflictError => e
    report_error(e, message: "HCA link refused: #{e.message}")
    redirect_to hca_failure_path, alert: "That Hack Club account already has its own Hackatime account. Sign out and sign in with Hack Club to use it, or ask in #hackatime-help on Slack if you need this one instead."
  end

  def parse_slack_state(raw_state)
    JSON.parse(raw_state)
  rescue JSON::ParserError, TypeError
    nil
  end

  def valid_oauth_state?(provider:, session_key:, received_nonce:)
    expected_nonce = session[session_key]

    if expected_nonce.blank? || received_nonce.blank?
      Rails.logger.warn("#{provider} OAuth state missing expected=#{expected_nonce.present?} received=#{received_nonce.present?}")
      return false
    end

    unless ActiveSupport::SecurityUtils.secure_compare(received_nonce.to_s, expected_nonce.to_s)
      Rails.logger.warn("#{provider} OAuth state mismatch")
      return false
    end

    # Invalid or stale callbacks must not consume a newer attempt's state.
    session.delete(session_key)
    true
  end

  # Handles OAuth callback errors. Returns true if a redirect was performed.
  def handle_oauth_error(provider, redirect_path:, alert_label:)
    return false if params[:error].blank?

    if params[:error] == "access_denied"
      redirect_to redirect_path, alert: "Sign in cancelled"
      return true
    end

    report_message("#{provider} OAuth error: #{params[:error]}")
    redirect_to redirect_path, alert: "Failed to authenticate with #{alert_label}. Error ID: #{Sentry.last_event_id}"
    true
  end
end
