require 'swagger_helper'

RSpec.describe 'Api::V1::Badges', type: :request do
  def create_heartbeat(user, project, time)
    create(:heartbeat,
      user: user,
      time: time,
      project: project,
      language: 'Ruby',
      editor: 'VS Code',
      source_type: :direct_entry,
      branch: 'main',
      category: 'coding',
      is_write: false,
      operating_system: 'linux',
      machine: 'badge-machine'
    )
  end

  # Two heartbeats a few minutes apart so duration_seconds > 0 (the first
  # heartbeat in a series contributes 0 because LAG(time) is NULL).
  def log_time(user, project, seconds: 600)
    base = Time.current.to_i - seconds
    create_heartbeat(user, project, base)
    create_heartbeat(user, project, base + seconds)
  end

  path '/api/v1/badge/{user_id}/project/{project}' do
    get('Generate a shields.io coding-time badge for one project') do
      tags 'Badges'
      description <<~DESC
        Redirects (307) to an img.shields.io badge URL showing the coding time a
        user has logged on one project, matched by its exact name. URL-encode
        the name, e.g. `Pokemon%20Hackpad`. Separate several names with commas
        to show their combined time, e.g. `Pokemon%20Hackpad,Pokemon-Hackpad`;
        encode a comma inside a name as `%2C`. Accepts the same `label`, `color`,
        `aliases` and shields.io pass-through query parameters as the legacy
        endpoint.
      DESC
      security []

      parameter name: :user_id, in: :path, type: :string, required: true,
                description: 'User identifier: Slack UID, username, or numeric internal ID.'
      parameter name: :project, in: :path, type: :string, required: true,
                description: 'Exact project name, or several comma-separated names.'

      before do
        stub_request(:get, /img\.shields\.io/).to_return(status: 200, body: '<svg/>', headers: { 'Content-Type' => 'image/svg+xml' })
      end

      response(307, 'redirect to the shields.io badge image') do
        let(:badge_user) { create(:user, slack_uid: "UPROJ#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true) }
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'Pokemon-Hackpad' }

        before { log_time(badge_user, 'Pokemon-Hackpad') }

        run_test!
      end

      response(404, 'project not found') do
        let(:badge_user) { create(:user, slack_uid: "UPROJ#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true) }
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'missing' }

        schema '$ref' => '#/components/schemas/Error'
        run_test!
      end
    end
  end

  path '/api/v1/badge/{user_id}/repo/{owner}/{name}' do
    get('Generate a shields.io coding-time badge for a repository') do
      tags 'Badges'
      description <<~DESC
        Redirects (307) to an img.shields.io badge URL showing the coding time a
        user has logged across every project they linked to the repository.
        Accepts the same `label`, `color`, `aliases` and shields.io pass-through
        query parameters as the legacy endpoint.
      DESC
      security []

      parameter name: :user_id, in: :path, type: :string, required: true,
                description: 'User identifier: Slack UID, username, or numeric internal ID.'
      parameter name: :owner, in: :path, type: :string, required: true,
                description: 'Repository owner, e.g. "hackclub".'
      parameter name: :name, in: :path, type: :string, required: true,
                description: 'Repository name, e.g. "hackatime".'

      before do
        stub_request(:get, /img\.shields\.io/).to_return(status: 200, body: '<svg/>', headers: { 'Content-Type' => 'image/svg+xml' })
      end

      response(307, 'redirect to the shields.io badge image') do
        let(:badge_user) { create(:user, slack_uid: "UREPO#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true) }
        let(:user_id) { badge_user.slack_uid }
        let(:owner) { 'hackclub' }
        let(:name) { 'hackatime' }

        before do
          repository = create(:repository, owner: 'hackclub', name: 'hackatime')
          create(:project_repo_mapping, user: badge_user, project_name: 'hackatime', repository: repository)
          log_time(badge_user, 'hackatime')
        end

        run_test!
      end

      response(404, 'no project is linked to the repository') do
        let(:badge_user) { create(:user, slack_uid: "UREPO#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true) }
        let(:user_id) { badge_user.slack_uid }
        let(:owner) { 'hackclub' }
        let(:name) { 'missing' }

        schema '$ref' => '#/components/schemas/Error'
        run_test!
      end
    end
  end

  path '/api/v1/badge/{user_id}/{project}' do
    get('Generate a shields.io coding-time badge for a project (legacy)') do
      tags 'Badges'
      description <<~DESC
        Redirects (307) to an img.shields.io badge URL showing the total coding
        time a user has logged on a project. The endpoint is public (no auth) but
        only works for users who have not disabled public stats lookup.

        `user_id` is matched, in order, against the user's Slack UID, then
        username, then (only when the value is all digits) the internal numeric
        ID. `project` may be a raw project name (e.g. `hackatime`) or an
        `owner/repo` pair (e.g. `hackclub/hackatime`). An exact project name
        wins; otherwise `owner/repo` sums every project linked to that
        repository. Prefer the `/project/` and `/repo/` endpoints, which are
        unambiguous.

        Any additional query parameters not consumed below (e.g. `style`, `logo`,
        `logoColor`, `labelColor`) are passed straight through to shields.io.
      DESC
      security []

      parameter name: :user_id, in: :path, type: :string, required: true,
                description: 'User identifier: Slack UID, username, or numeric internal ID.'
      parameter name: :project, in: :path, type: :string, required: true,
                description: 'Project name (e.g. "hackatime") or "owner/repo" (e.g. "hackclub/hackatime").'
      parameter name: :label, in: :query, type: :string, required: false,
                description: 'Left-hand text of the badge. Default: "hackatime".'
      parameter name: :color, in: :query, type: :string, required: false,
                description: 'Badge color passed to shields.io (any shields.io-accepted color). Default: "blue".'
      parameter name: :aliases, in: :query, type: :string, required: false,
                description: 'Comma-separated list of additional project names whose coding time is summed into the total.'

      # img.shields.io is an external host; the test issues a real redirect, so
      # stub it out to avoid net connections (WebMock is enabled).
      before do
        stub_request(:get, /img\.shields\.io/).to_return(status: 200, body: '<svg/>', headers: { 'Content-Type' => 'image/svg+xml' })
      end

      response(307, 'redirect to the shields.io badge image') do
        let(:badge_user) do
          create(:user, slack_uid: "UBADGE#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true)
        end
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'hackatime' }
        let(:label) { nil }
        let(:color) { nil }
        let(:aliases) { nil }

        before { log_time(badge_user, 'hackatime') }

        run_test! do |response|
          expect(response.status).to eq(307)
          expect(response.headers['Location']).to start_with('https://img.shields.io/badge/')
        end
      end

      response(404, 'user not found') do
        let(:user_id) { 'definitely-no-such-user' }
        let(:project) { 'hackatime' }
        let(:label) { nil }
        let(:color) { nil }
        let(:aliases) { nil }

        schema '$ref' => '#/components/schemas/Error'
        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('User not found')
        end
      end

      response(403, 'user has disabled public stats lookup') do
        let(:badge_user) do
          create(:user, slack_uid: "UPRIV#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: false)
        end
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'hackatime' }
        let(:label) { nil }
        let(:color) { nil }
        let(:aliases) { nil }

        schema '$ref' => '#/components/schemas/Error'
        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('User has disabled public stats')
        end
      end

      response(404, 'project not found') do
        let(:badge_user) do
          create(:user, slack_uid: "UNOPROJ#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true)
        end
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'a-project-with-no-heartbeats' }
        let(:label) { nil }
        let(:color) { nil }
        let(:aliases) { nil }

        schema '$ref' => '#/components/schemas/Error'
        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('Project not found')
        end
      end

      response(400, 'project has no countable coding time') do
        # A single heartbeat resolves the project name (so it isn't a 404) but
        # yields duration_seconds == 0, triggering `head :bad_request`.
        let(:badge_user) do
          create(:user, slack_uid: "UZERO#{SecureRandom.hex(4)}", timezone: 'UTC', allow_public_stats_lookup: true)
        end
        let(:user_id) { badge_user.slack_uid }
        let(:project) { 'hackatime' }
        let(:label) { nil }
        let(:color) { nil }
        let(:aliases) { nil }

        before { create_heartbeat(badge_user, 'hackatime', Time.current.to_i) }

        run_test! do |response|
          expect(response.status).to eq(400)
        end
      end
    end
  end

  it 'supports project names containing dots' do
    badge_user = create(:user,
      slack_uid: "UDOTTED#{SecureRandom.hex(4)}",
      timezone: 'UTC',
      allow_public_stats_lookup: true
    )
    repository = create(:repository,
      url: 'https://github.com/pimlico/pimlico.dev',
      host: 'github.com',
      owner: 'pimlico',
      name: 'pimlico.dev'
    )
    create(:project_repo_mapping, user: badge_user, project_name: 'pimlico.dev', repository: repository)
    log_time(badge_user, 'pimlico.dev')

    get "/api/v1/badge/#{badge_user.slack_uid}/pimlico/pimlico.dev"

    expect(response).to have_http_status(:temporary_redirect)
    expect(response.headers['Location']).to start_with('https://img.shields.io/badge/')
  end
end
