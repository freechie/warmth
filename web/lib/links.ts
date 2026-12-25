const DEFAULT_DOWNLOAD_URL =
  "https://github.com/freechie/warmth/releases/latest";

function safeHttpsUrl(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return DEFAULT_DOWNLOAD_URL;
  try {
    const parsed = new URL(trimmed);
    return parsed.protocol === "https:" ? parsed.toString() : DEFAULT_DOWNLOAD_URL;
  } catch {
    return DEFAULT_DOWNLOAD_URL;
  }
}

export const SUPPORT_EMAIL = "jrm90@me.com";
export const SUPPORT_MAILTO = `mailto:${SUPPORT_EMAIL}`;
export const REPO_URL = "https://github.com/freechie/warmth";

export const DOWNLOAD_URL = safeHttpsUrl(process.env.NEXT_PUBLIC_DOWNLOAD_URL || "");
