require "test_helper"

class Admin::ExtensionPagesControllerTest < ActionDispatch::IntegrationTest
  teardown { PrivateExtension.load }

  test "superadmins see a page and its link from the extension" do
    load_extension(<<~RUBY)
      module HackatimeSecrets
        def self.admin_links(viewer:) = [ { id: "birthdays", label: "Birthdays" } ]
        def self.admin_page(id:, viewer:) = ({ title: "Birthdays", description: "", empty_text: "", people: [] } if id == "birthdays")
      end
    RUBY
    sign_in_as(create(:user, :superadmin))

    get admin_extension_page_path("birthdays")
    assert_response :success
    assert_inertia_component "Admin/ExtensionPage"
    link = inertia.props.dig("layout", "nav", "superadmin_links").find { it["label"] == "Birthdays" }
    assert_equal [ admin_extension_page_path("birthdays"), true ], link.values_at("href", "active")

    get admin_extension_page_path("other")
    assert_response :not_found

    sign_in_as(create(:user, :admin))
    get admin_extension_page_path("birthdays")
    assert_response :not_found
  end

  test "the extension handles changes to a page's setting" do
    load_extension(<<~RUBY)
      module HackatimeSecrets
        def self.update_admin_page(id:, viewer:, value:) = ({ notice: "\#{id} is now \#{value}" } if viewer.admin_level_ultraadmin?)
      end
    RUBY

    { ultraadmin: [ :notice, "birthdays is now 7" ], superadmin: [ :alert, "Could not save that change." ] }.each do |level, (type, message)|
      sign_in_as(create(:user, admin_level: level))
      patch admin_extension_page_path("birthdays"), params: { value: 7 }
      assert_redirected_to admin_extension_page_path("birthdays")
      assert_equal message, flash[type]
    end

    sign_in_as(create(:user, :admin))
    patch admin_extension_page_path("birthdays"), params: { value: 7 }
    assert_response :not_found
  end

  test "pages are not found without an extension" do
    PrivateExtension.load("/nonexistent")
    sign_in_as(create(:user, :superadmin))

    get admin_extension_page_path("birthdays")
    assert_response :not_found
  end

  private

  def load_extension(source)
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "init.rb"), source)
      PrivateExtension.load(directory)
    end
  end
end
