"use client";

import { useSyncExternalStore } from "react";
import { DARK_MEDIA_QUERY, THEME_STORAGE_KEY } from "@/lib/links";

const THEME_KEY = THEME_STORAGE_KEY;
const THEME_EVENT = "warmth-theme-change";

export function getCurrentTheme(): boolean {
  if (typeof document === "undefined") return false;
  return document.documentElement.classList.contains("dark");
}

export function setSiteTheme(dark: boolean) {
  if (typeof document === "undefined") return;
  document.documentElement.classList.toggle("dark", dark);
  try {
    localStorage.setItem(THEME_KEY, dark ? "dark" : "light");
  } catch {
    // ignore storage errors
  }
  window.dispatchEvent(new CustomEvent(THEME_EVENT, { detail: { dark } }));
}

function subscribeTheme(callback: () => void) {
  const media = window.matchMedia(DARK_MEDIA_QUERY);
  const onStorage = (event: StorageEvent) => {
    if (event.key === THEME_KEY || event.key === null) {
      const dark =
        event.newValue === null
          ? media.matches
          : event.newValue === "dark";
      document.documentElement.classList.toggle("dark", dark);
      callback();
    }
  };
  const onMediaChange = () => {
    let saved: string | null = null;
    try {
      saved = localStorage.getItem(THEME_KEY);
    } catch {
      saved = null;
    }
    if (saved === null) {
      document.documentElement.classList.toggle("dark", media.matches);
      callback();
    }
  };
  window.addEventListener(THEME_EVENT, callback);
  window.addEventListener("storage", onStorage);
  media.addEventListener("change", onMediaChange);
  return () => {
    window.removeEventListener(THEME_EVENT, callback);
    window.removeEventListener("storage", onStorage);
    media.removeEventListener("change", onMediaChange);
  };
}

export function useSiteTheme(): boolean {
  return useSyncExternalStore(subscribeTheme, getCurrentTheme, () => false);
}

export function ThemeToggle() {
  const dark = useSiteTheme();

  return (
    <button
      type="button"
      onClick={() => setSiteTheme(!dark)}
      aria-label={dark ? "Switch to light mode" : "Switch to dark mode"}
      title={dark ? "Switch to light mode" : "Switch to dark mode"}
      className="flex h-8 w-8 items-center justify-center rounded-full border border-black/10 bg-white/70 text-[#1d1d1f] transition hover:bg-black/[0.06] dark:border-white/15 dark:bg-white/10 dark:text-[#f5f5f7] dark:hover:bg-white/20"
    >
      {dark ? (
        <svg
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth={1.8}
          strokeLinecap="round"
          strokeLinejoin="round"
          className="h-4 w-4"
          aria-hidden="true"
        >
          <circle cx="12" cy="12" r="4" />
          <path d="M12 2.5v2.2M12 19.3v2.2M4.9 4.9l1.6 1.6M17.5 17.5l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.9 19.1l1.6-1.6M17.5 6.5l1.6-1.6" />
        </svg>
      ) : (
        <svg
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth={1.8}
          strokeLinecap="round"
          strokeLinejoin="round"
          className="h-4 w-4"
          aria-hidden="true"
        >
          <path d="M21 12.8A8.5 8.5 0 1 1 11.2 3a6.7 6.7 0 0 0 9.8 9.8z" />
        </svg>
      )}
    </button>
  );
}
