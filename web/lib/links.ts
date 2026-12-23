const DEFAULT_DOWNLOAD_URL =
  "https://github.com/freechie/warmth/releases/latest";
const rawDownloadUrl = process.env.NEXT_PUBLIC_DOWNLOAD_URL || "";

export const DOWNLOAD_URL = /^https?:\/\//i.test(rawDownloadUrl)
  ? rawDownloadUrl
  : DEFAULT_DOWNLOAD_URL;
