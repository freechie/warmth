"use client";

import { useEffect, useRef, useState } from "react";
import { HOMEBREW_INSTALL_COMMAND } from "@/lib/links";

export function HomebrewInstallCard() {
  const [copied, setCopied] = useState(false);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  async function copyCommand() {
    try {
      await navigator.clipboard.writeText(HOMEBREW_INSTALL_COMMAND);
      setCopied(true);
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
      timerRef.current = window.setTimeout(() => {
        setCopied(false);
        timerRef.current = null;
      }, 2000);
    } catch {
      setCopied(false);
    }
  }

  return (
    <div className="rounded-2xl border border-black/8 bg-white p-5 shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <div>
          <h3 className="text-sm font-semibold">Install with Homebrew</h3>
          <p className="mt-0.5 text-xs text-black/60 dark:text-white/60">
            Installs both Warmth.app and the{" "}
            <code className="font-mono">warmth</code> CLI.
          </p>
        </div>
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-[#1e1e1e] px-3.5 py-2.5 text-zinc-100">
          <code className="overflow-x-auto font-mono text-xs">
            {HOMEBREW_INSTALL_COMMAND}
          </code>
          <button
            type="button"
            onClick={copyCommand}
            className="shrink-0 cursor-pointer rounded-full border border-white/15 bg-white/10 px-3 py-1 text-xs font-medium text-white transition hover:bg-white/20"
          >
            {copied ? "Copied" : "Copy"}
          </button>
          <span role="status" aria-live="polite" className="sr-only">
            {copied ? "Homebrew install command copied to clipboard" : ""}
          </span>
        </div>
      </div>
    </div>
  );
}
