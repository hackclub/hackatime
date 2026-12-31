# Pages for superadmins whose content comes from the private extension.
class Admin::ExtensionPagesController < Admin::BaseController
  before_action -> { require_admin_level!(:superadmin) }

  def show
    page = PrivateExtension.call(:admin_page, id: params[:id], viewer: current_user)
    raise ActionController::RoutingError, "Not Found" unless page

    render inertia: "Admin/ExtensionPage", props: { id: params[:id], **page }
  end

  # The extension decides who may change the page's setting and to what.
  def update
    message = PrivateExtension.call(:update_admin_page, id: params[:id], viewer: current_user, value: params.permit(:value)[:value])
    redirect_to admin_extension_page_path(params[:id]), message || { alert: "Could not save that change." }
  end
end
