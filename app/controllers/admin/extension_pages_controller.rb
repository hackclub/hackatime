# Pages for superadmins whose content comes from the private extension.
class Admin::ExtensionPagesController < Admin::BaseController
  before_action -> { require_admin_level!(:superadmin) }

  def show
    page = PrivateExtension.call(:admin_page, id: params[:id], viewer: current_user)
    raise ActionController::RoutingError, "Not Found" unless page

    render inertia: "Admin/ExtensionPage", props: page
  end
end
