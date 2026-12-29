const DEFAULT_DOWNLOAD_URL =
  "https://github.com/freechie/warmth/releases/latest";

export function safeHttpsUrl(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return DEFAULT_DOWNLOAD_URL;
  try {
    const parsed = new URL(trimmed);
    return parsed.protocol === "https:" ? parsed.toString() : DEFAULT_DOWNLOAD_URL;
  } catch {
    return DEFAULT_DOWNLOAD_URL;
  }
}

function safeHttpsOrigin(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return "";
  try {
    const parsed = new URL(trimmed);
    return parsed.protocol === "https:" ? parsed.origin : "";
  } catch {
    return "";
  }
}

export const SUPPORT_EMAIL = "jrm90@me.com";
export const SUPPORT_MAILTO = `mailto:${SUPPORT_EMAIL}`;
export const REPO_URL = "https://github.com/freechie/warmth";
export const THEME_STORAGE_KEY = "warmth-theme";
export const DARK_MEDIA_QUERY = "(prefers-color-scheme: dark)";

export const DOWNLOAD_URL = safeHttpsUrl(process.env.NEXT_PUBLIC_DOWNLOAD_URL || "");
export const LICENSE_SERVER_ORIGIN = safeHttpsOrigin(
  process.env.NEXT_PUBLIC_LICENSE_SERVER || "",
);
export const WEB_CHECKOUT_URL = LICENSE_SERVER_ORIGIN
  ? `${LICENSE_SERVER_ORIGIN}/web-checkout`
  : "";
export const PRIVACY_SECURITY_SETTINGS_URL =
  "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension";
export const QUARANTINE_COMMAND =
  "xattr -dr com.apple.quarantine /Applications/Warmth.app";
export const HOMEBREW_INSTALL_COMMAND =
  "brew install --cask freechie/tap/warmth";
