export type FlashData = {
  notice?: string;
  alert?: string;
};

export type SharedProps = {};

export type NavLink = {
  label: string;
  href?: string;
  active?: boolean;
  badge?: number | null;
  action?: string;
  inertia?: boolean;
  tool?: string;
};

export type AdminLevel =
  | "default"
  | "superadmin"
  | "admin"
  | "viewer"
  | "ultraadmin";

export type NavCurrentUser = {
  display_name: string;
  avatar_url?: string | null;
  title: string;
  country_code?: string | null;
  country_name?: string | null;
  streak_days?: number | null;
  admin_level: AdminLevel;
};

export type LayoutNav = {
  flash: { message: string; class_name: string }[];
  user_present: boolean;
  current_user?: NavCurrentUser | null;
  links: NavLink[];
  dev_links: NavLink[];
  admin_links: NavLink[];
  viewer_links: NavLink[];
  superadmin_links: NavLink[];
  ultraadmin_links?: NavLink[];
};

export type Footer = {
  git_version: string;
  commit_link: string;
  server_start_time_ago: string;
  heartbeat_recent_count: number;
  heartbeat_recent_imported_count: number;
  query_stats?: {
    count: number;
    cache_count: number;
  };
  active_users_graph: { height: number; users: number }[];
};

export type CurrentlyHackingUser = {
  id: number;
  display_name?: string;
  slack_uid?: string;
  avatar_url?: string;
  active_project?: { name: string; repo_url?: string | null };
};

export type LayoutProps = {
  nav: LayoutNav;
  footer: Footer;
  theme: {
    name: string;
    color_scheme: "dark" | "light";
    theme_color: string;
  };
  csp_nonce?: string;
  currently_hacking: {
    count: number;
    users: CurrentlyHackingUser[];
    interval: number;
  };
  csrf_token: string;
  hide_sidebar: boolean;
  hide_footer: boolean;
  full_width: boolean;
  viewport_fit: boolean;
  show_stop_impersonating: boolean;
};

type LeaderboardEntryUser = {
  display_name: string;
  avatar_url: string | null;
  profile_path: string | null;
  verified: boolean;
  country_code: string | null;
};

export type LeaderboardEntry = {
  user_id: number;
  total_seconds: number;
  streak_count: number;
  is_current_user: boolean;
  user: LeaderboardEntryUser;
  active_project: { name: string; repo_url: string | null } | null;
};

export type LeaderboardMeta = {
  date_range_text: string;
  updated_at: string;
  finished_generating: boolean;
  generation_duration_seconds: number | null;
};

export type LeaderboardCountry = {
  code: string | null;
  name: string | null;
  available: boolean;
};

export type LeaderboardEntriesPayload = {
  entries: LeaderboardEntry[];
  total: number;
};

export type LeaderboardExtraCell = {
  text: string;
  value: number | null; // 0 to 1, null when unknown
  tone: "good" | "warn" | "bad" | "muted";
  title: string;
};

export type LeaderboardExtraColumn = {
  label: string;
  note: string | null;
  refreshing: boolean;
  cells: Record<string, LeaderboardExtraCell>;
};

export type ActivityGraphData = {
  start_date: string;
  end_date: string;
  duration_by_date: Record<string, number>;
  busiest_day_seconds: number;
  timezone_label: string;
};

export type ProjectStats = {
  total_time: number;
  total_time_label: string;
  file_count: number;
  language_stats: Record<string, number>;
  language_colors: Record<string, string>;
  editor_stats: Record<string, number>;
  os_stats: Record<string, number>;
  category_stats: Record<string, number>;
  file_stats: [string, number][];
  branch_stats: [string, number][];
  activity_graph: ActivityGraphData;
};

export type FilterableDashboardData = {
  total_time: number;
  total_heartbeats: number;
  top_project: string | null;
  top_language: string | null;
  top_editor: string | null;
  top_operating_system: string | null;
  top_category: string | null;
  language_colors: Record<string, string>;
  singular_project: boolean;
  singular_language: boolean;
  singular_operating_system: boolean;
  singular_editor: boolean;
  singular_category: boolean;
  project_durations: Record<string, number>;
  language_stats: Record<string, number>;
  editor_stats: Record<string, number>;
  operating_system_stats: Record<string, number>;
  category_stats: Record<string, number>;
  coding_category_stats: Partial<Record<"ai coding" | "coding", number>>;
  weekly_project_stats: Record<string, Record<string, number>>;
  coding_rhythm: {
    duration_by_slot: Record<string, number>;
    timezone_label: string;
  };
  project: string[];
  language: string[];
  editor: string[];
  operating_system: string[];
  category: string[];
  selected_interval: string;
  selected_from: string;
  selected_to: string;
  coding_time_average: {
    average_seconds: number;
    total_seconds: number;
    day_count: number;
    period_label: string;
  } | null;
  selected_project: string[];
  selected_language: string[];
  selected_editor: string[];
  selected_operating_system: string[];
  selected_category: string[];
};

export type TodayStats = {
  show_logged_time_sentence: boolean;
  todays_duration_display: string;
  todays_languages: string[];
  todays_editors: string[];
};

export type ProjectShowProps = {
  page_title: string;
  project_name: string;
  since_date?: string | null;
  repo_url?: string | null;
  is_shared: boolean;
  share_url?: string | null;
  interval?: string | null;
  from?: string | null;
  to?: string | null;
  project_stats?: ProjectStats;
};

export type PublicProjectShowProps = {
  page_title: string;
  project_name: string;
  username: string;
  since_date?: string | null;
  repo_url?: string | null;
  total_time_label: string;
  file_count: number;
  language_stats: Record<string, number>;
  language_colors: Record<string, string>;
  file_stats: [string, number][];
  branch_stats: [string, number][];
};

export type ProgrammingGoalProgress = {
  id: string;
  period: "day" | "week" | "month";
  target_seconds: number;
  tracked_seconds: number;
  completion_percent: number;
  complete: boolean;
  languages: string[];
  projects: string[];
  period_end: string;
};
