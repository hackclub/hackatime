require "application_system_test_case"

class LeaderboardsTest < ApplicationSystemTestCase
  teardown { PrivateExtension.load }

  test "sorts by the column from a private extension" do
    low, high, unknown = %w[low_user high_user unknown_user].map { create(:user, :with_email, username: it) }
    [ Date.current, Time.current.utc.to_date ].uniq.each do |date|
      board = create(:leaderboard, start_date: date, period_type: :daily, timezone_utc_offset: nil, finished_generating_at: Time.current)
      { unknown => 900, low => 600, high => 300 }.each { |user, total_seconds| create(:leaderboard_entry, leaderboard: board, user:, total_seconds:) }
    end
    load_extension(<<~RUBY)
      module HackatimeSecrets
        def self.leaderboard_column?(viewer:) = true
        def self.leaderboard_column(leaderboard:, user_ids:)
          cells = { #{low.id} => 0.1, #{high.id} => 0.9 }.transform_values do |value|
            { text: "Luck \#{value}", value:, tone: "good", title: "Luck" }
          end
          { label: "luck", note: "2 of 3 known", refreshing: false, cells: }
        end
      end
    RUBY

    sign_in_as(low)
    visit leaderboards_path
    assert_text "2 of 3 known"
    assert_text "Luck 0.9"
    assert_order "unknown_user", "low_user", "high_user"

    choose_sort "Highest luck"
    assert_order "high_user", "low_user", "unknown_user"

    choose_sort "Lowest luck"
    assert_order "low_user", "high_user", "unknown_user"
  end

  private

  def choose_sort(label)
    find("#leaderboard-sort").click
    find("[role='option']", text: label).click
  end

  def assert_order(*usernames)
    assert_text(/#{usernames.join(".*")}/m)
  end

  def load_extension(source)
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "init.rb"), source)
      PrivateExtension.load(directory)
    end
  end
end
