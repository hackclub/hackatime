// Trust levels in the order admins see them. The code is the number the
// timeline prompt accepts as a shortcut for the colour.
export const TRUST_LEVELS = [
  { level: "green", code: "1", emoji: "🟢", meaning: "Trusted" },
  { level: "yellow", code: "2", emoji: "🟡", meaning: "Suspected" },
  { level: "red", code: "3", emoji: "🔴", meaning: "Convicted (banned)" },
  { level: "blue", code: "4", emoji: "🔵", meaning: "Unscored" },
] as const;

export type TrustLevel = (typeof TRUST_LEVELS)[number];

export const findTrustLevel = (level: string) =>
  TRUST_LEVELS.find((trust) => trust.level === level);

export const trustEmoji = (level: string) => findTrustLevel(level)?.emoji ?? "";

export const trustName = (level: string) =>
  level[0].toUpperCase() + level.slice(1);

const ADMIN_BADGES: Record<string, { label: string; className: string }> = {
  ultraadmin: {
    label: "ultraadmin",
    className: "border-purple-400 text-purple-400",
  },
  superadmin: { label: "superadmin", className: "border-red text-red" },
  admin: { label: "admin", className: "border-yellow text-yellow" },
  viewer: { label: "viewer", className: "border-blue text-blue" },
};

export const adminBadge = (level: string | null) =>
  level ? ADMIN_BADGES[level] : undefined;
