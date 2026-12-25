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

export const DOWNLOAD_URL = safeHttpsUrl(process.env.NEXT_PUBLIC_DOWNLOAD_URL || "");
