require "test_helper"

class My::ProjectMergesTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user, username: "merger")
    [ "yerba-os", "Yerba OS" ].each do |project|
      create(:heartbeat, user: @user, project:, category: "coding", time: 1.day.ago.to_i, source_type: :test_entry)
    end
    sign_in_as @user
  end

  test "merges, redirects the old project page and unmerges" do
    patch merge_my_project_repo_mapping_path(project_name: "Yerba OS"), params: { merged_projects: [ "yerba-os" ] }
    assert_equal({ "yerba-os" => "Yerba OS" }, @user.project_repo_mappings.merges)

    get my_project_path(project_name: "yerba-os")
    assert_redirected_to my_project_path(project_name: "Yerba OS")

    get my_project_path(project_name: "Yerba OS")
    assert_inertia_props merged_projects: [ "yerba-os" ]

    patch merge_my_project_repo_mapping_path(project_name: "Yerba OS"), params: { merged_projects: [] }, as: :json
    assert_empty @user.project_repo_mappings.merges
  end

  test "shows reviewers and visitors what was merged" do
    @user.project_repo_mappings.create!(project_name: "Yerba OS", public_shared_at: Time.current)
    @user.project_repo_mappings.create!(project_name: "yerba-os").merge_into!("Yerba OS")

    get profile_project_path(username: "merger", project_name: "Yerba OS")
    assert_inertia_props merged_projects: [ "yerba-os" ]

    key = create(:admin_api_key)
    get "/api/admin/v1/user/projects", params: { user_id: @user.id }, headers: { "Authorization" => "Bearer #{key.token}" }
    projects = response.parsed_body["projects"].index_by { |p| p["name"] }
    assert_equal "Yerba OS", projects.dig("yerba-os", "merged_into")
    assert_nil projects.dig("Yerba OS", "merged_into")
  end

  test "unmerges even when the target's own heartbeats are hidden" do
    @user.project_repo_mappings.create!(project_name: "yerba-os").merge_into!("Yerba OS")
    HeartbeatExclusion.create!(user: @user, kind: :project_deletion, project: "Yerba OS")

    patch merge_my_project_repo_mapping_path(project_name: "Yerba OS"), params: { merged_projects: [] }, as: :json

    assert_empty @user.project_repo_mappings.merges
  end

  test "refuses to merge into a project that does not exist" do
    patch merge_my_project_repo_mapping_path(project_name: "yerba-os"), params: { merged_projects: [ "nope" ] }

    assert_empty @user.project_repo_mappings.merges
  end

  test "a merged project's share link stops working" do
    mapping = @user.project_repo_mappings.create!(project_name: "yerba-os", public_shared_at: Time.current)
    mapping.merge_into!("Yerba OS")

    get profile_project_path(username: "merger", project_name: "yerba-os")

    assert_response :not_found
  end
end
