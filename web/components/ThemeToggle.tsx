"use client";

import { useSyncExternalStore } from "react";
import { DARK_MEDIA_QUERY, THEME_STORAGE_KEY } from "@/lib/links";

export type ThemePreference = "system" | "light" | "dark";

const THEME_KEY = THEME_STORAGE_KEY;
const THEME_EVENT = "warmth-theme-change";

function applyThemeDom(dark: boolean) {
  document.documentElement.classList.toggle("dark", dark);
  document.documentElement.style.colorScheme = dark ? "dark" : "light";
}

export function getThemePreference(): ThemePreference {
  if (typeof window === "undefined") return "system";
  try {
    const saved = localStorage.getItem(THEME_KEY);
    if (saved === "light" || saved === "dark") return saved;
  } catch {
    // ignore storage errors
  }
  return "system";
}

export function getCurrentTheme(): boolean {
  if (typeof document === "undefined") return false;
  return document.documentElement.classList.contains("dark");
}

export function setThemePreference(pref: ThemePreference) {
  if (typeof document === "undefined") return;
  try {
    if (pref === "system") {
      localStorage.removeItem(THEME_KEY);
    } else {
      localStorage.setItem(THEME_KEY, pref);
    }
  } catch {
    // ignore storage errors
  }
  const dark =
    pref === "system"
      ? window.matchMedia(DARK_MEDIA_QUERY).matches
      : pref === "dark";
  applyThemeDom(dark);
  window.dispatchEvent(new CustomEvent(THEME_EVENT, { detail: { pref, dark } }));
}

export function setSiteTheme(dark: boolean) {
  setThemePreference(dark ? "dark" : "light");
}

function subscribeTheme(callback: () => void) {
  const media = window.matchMedia(DARK_MEDIA_QUERY);
  const onStorage = (event: StorageEvent) => {
    if (event.key === THEME_KEY || event.key === null) {
      const dark =
        event.newValue === "light"
          ? false
          : event.newValue === "dark"
            ? true
            : media.matches;
      applyThemeDom(dark);
      callback();
    }
  };
  const onMediaChange = () => {
    if (getThemePreference() === "system") {
      applyThemeDom(media.matches);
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

export function useThemePreference(): ThemePreference {
  return useSyncExternalStore(subscribeTheme, getThemePreference, () => "system");
}

export function useSiteTheme(): boolean {
  return useSyncExternalStore(subscribeTheme, getCurrentTheme, () => false);
}

const THEME_OPTIONS: ReadonlyArray<{
  id: ThemePreference;
  label: string;
}> = [
  { id: "system", label: "System theme" },
  { id: "light", label: "Light theme" },
  { id: "dark", label: "Dark theme" },
];

function ThemeIcon({ id }: { id: ThemePreference }) {
  if (id === "system") {
    return (
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={1.8}
        strokeLinecap="round"
        strokeLinejoin="round"
        className="h-3.5 w-3.5"
        aria-hidden="true"
      >
        <rect x="3" y="4" width="18" height="12" rx="2" />
        <path d="M8 20h8M12 16v4" />
      </svg>
    );
  }
  if (id === "light") {
    return (
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={1.8}
        strokeLinecap="round"
        strokeLinejoin="round"
        className="h-3.5 w-3.5"
        aria-hidden="true"
      >
        <circle cx="12" cy="12" r="4" />
        <path d="M12 2.5v2.2M12 19.3v2.2M4.9 4.9l1.6 1.6M17.5 17.5l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.9 19.1l1.6-1.6M17.5 6.5l1.6-1.6" />
      </svg>
    );
  }
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      className="h-3.5 w-3.5"
      aria-hidden="true"
    >
      <path d="M21 12.8A8.5 8.5 0 1 1 11.2 3a6.7 6.7 0 0 0 9.8 9.8z" />
    </svg>
  );
}

export function ThemeToggle() {
  const pref = useThemePreference();

  const handleKeyDown = (
    event: React.KeyboardEvent<HTMLButtonElement>,
    index: number,
  ) => {
    let nextIndex: number | null = null;
    if (event.key === "ArrowRight" || event.key === "ArrowDown") {
      nextIndex = (index + 1) % THEME_OPTIONS.length;
    } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
      nextIndex = (index - 1 + THEME_OPTIONS.length) % THEME_OPTIONS.length;
    }
    if (nextIndex === null) return;
    event.preventDefault();
    setThemePreference(THEME_OPTIONS[nextIndex].id);
    const group = event.currentTarget.parentElement;
    const buttons = group?.querySelectorAll<HTMLButtonElement>('[role="radio"]');
    buttons?.[nextIndex]?.focus();
  };

  return (
    <div
      role="radiogroup"
      aria-label="Color theme"
      className="inline-flex h-8 items-center rounded-full border border-black/10 bg-black/[0.04] p-0.5 dark:border-white/15 dark:bg-white/[0.07]"
    >
      {THEME_OPTIONS.map((option, index) => {
        const active = pref === option.id;
        return (
          <button
            key={option.id}
            type="button"
            role="radio"
            aria-checked={active}
            tabIndex={active ? 0 : -1}
            aria-label={option.label}
            title={option.label}
            onClick={() => setThemePreference(option.id)}
            onKeyDown={(e) => handleKeyDown(e, index)}
            className={`flex h-[26px] w-[26px] cursor-pointer items-center justify-center rounded-full transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] ${
              active
                ? "bg-white text-[#1d1d1f] shadow-xs dark:bg-white/18 dark:text-white"
                : "text-black/55 hover:text-[#1d1d1f] dark:text-white/55 dark:hover:text-white"
            }`}
          >
            <ThemeIcon id={option.id} />
          </button>
        );
      })}
    </div>
  );
}
