class Settings::PrivacyController < Settings::BaseController
  def update
    if @user.update(privacy_params)
      redirect_back(fallback_location: my_settings_privacy_path, notice: "Settings updated successfully")
    else
      flash.now[:error] = @user.errors.full_messages.to_sentence.presence || "Failed to update settings"
      render_settings_page(status: :unprocessable_entity)
    end
  end

  def rotate_api_key
    new_api_key = @user.rotate_api_keys!
    flash[:rotated_api_key] = new_api_key.token
    redirect_to my_settings_privacy_path, notice: "API key rotated successfully"
  rescue => e
    report_error(e, message: "error rotate #{e.class.name}")
    redirect_to my_settings_privacy_path, alert: "Unable to rotate API key"
  end

  def revoke_application
    OauthApplication.revoke_tokens_and_grants_for(params[:application_id], @user)
    redirect_to my_settings_privacy_path, notice: "Application access revoked"
  end

  private

  def page_props
    authorized_at = Doorkeeper::AccessToken.active_for(@user).group(:application_id).minimum(:created_at)
    # An app that revoked its own tokens still holds the key it was issued, so
    # it stays listed until the user removes it.
    key_issued_at = @user.api_keys.where.not(oauth_application_id: nil).group(:oauth_application_id).minimum(:created_at)
    connected_at = key_issued_at.merge(authorized_at) { |_id, issued, authorized| [ issued, authorized ].min }

    { user: {
        allow_public_stats_lookup: @user.allow_public_stats_lookup,
        leaderboard_opt_out: @user.leaderboard_opt_out,
        can_request_deletion: @user.can_request_deletion?
      },
      rotated_api_key: flash[:rotated_api_key],
      authorized_applications: OauthApplication.where(id: connected_at.keys).order(:name).map { |application|
        { id: application.id, name: application.name,
          authorized_at: "#{helpers.time_ago_in_words(connected_at.fetch(application.id))} ago" }
      },
      deletion_reason_details_max_length: DeletionRequest::MAX_REASON_DETAILS_LENGTH }
  end

  def privacy_params = params.require(:user).permit(:allow_public_stats_lookup, :leaderboard_opt_out)
end
