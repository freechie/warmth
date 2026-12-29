"use client";

import { useEffect, useRef, useState } from "react";
import { MacOSAlert } from "@/components/MacOSAlert";
import {
  PRIVACY_SECURITY_SETTINGS_URL,
  QUARANTINE_COMMAND,
} from "@/lib/links";

export function FirstLaunchGuide({ compact = false }: { compact?: boolean }) {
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
      await navigator.clipboard.writeText(QUARANTINE_COMMAND);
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

  const stepsContent = (
    <div className={compact ? "space-y-4 text-xs" : "space-y-5 text-sm"}>
      <ol className={compact ? "space-y-3" : "space-y-4"}>
        <li className="flex gap-3">
          <span className="mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-amber-500/15 text-xs font-semibold text-amber-700 dark:bg-amber-400/15 dark:text-amber-300">
            1
          </span>
          <p className="leading-relaxed text-black/75 dark:text-white/75">
            Open <code className="font-mono">Warmth.dmg</code>, drag{" "}
            <span className="font-medium text-[#1d1d1f] dark:text-white">
              Warmth.app
            </span>{" "}
            into{" "}
            <span className="font-medium text-[#1d1d1f] dark:text-white">
              Applications
            </span>
            , and double-click it once. Click{" "}
            <span className="font-medium text-[#1d1d1f] dark:text-white">
              Done
            </span>{" "}
            (or{" "}
            <span className="font-medium text-[#1d1d1f] dark:text-white">
              OK
            </span>
            ) on the &ldquo;Apple could not verify Warmth.app&rdquo; prompt.
          </p>
        </li>

        <li className="flex gap-3">
          <span className="mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-amber-500/15 text-xs font-semibold text-amber-700 dark:bg-amber-400/15 dark:text-amber-300">
            2
          </span>
          <div className="space-y-3">
            <p className="leading-relaxed text-black/75 dark:text-white/75">
              Open{" "}
              <span className="font-medium text-[#1d1d1f] dark:text-white">
                System Settings → Privacy &amp; Security
              </span>
              , scroll down to{" "}
              <span className="font-medium text-[#1d1d1f] dark:text-white">
                Security
              </span>
              , click{" "}
              <span className="font-medium text-[#1d1d1f] dark:text-white">
                Open Anyway
              </span>{" "}
              next to &ldquo;Warmth.app&rdquo; was blocked, and confirm with
              your Mac password or Touch ID.
            </p>

            {compact ? (
              <div className="flex flex-wrap items-center gap-3">
                <a
                  href={PRIVACY_SECURITY_SETTINGS_URL}
                  className="inline-flex items-center rounded-full bg-[#0071e3] px-4 py-2 text-xs font-medium text-white shadow-sm transition hover:bg-[#0077ed]"
                >
                  Open Privacy &amp; Security Settings
                </a>
                <span className="text-xs text-black/65 dark:text-white/65">
                  Opens System Settings directly on macOS (allow your browser
                  prompt if asked).
                </span>
              </div>
            ) : null}
          </div>
        </li>
      </ol>

      <details className="rounded-xl border border-black/8 bg-black/[0.02] px-4 py-3 dark:border-white/10 dark:bg-white/[0.03]">
        <summary className="cursor-pointer select-none text-xs font-medium text-black/70 dark:text-white/70">
          Prefer Terminal, or browser blocked the Settings link?
        </summary>
        <div className="mt-3 flex flex-wrap items-center justify-between gap-2 rounded-lg bg-[#1e1e1e] px-3.5 py-2.5 text-zinc-100">
          <code className="overflow-x-auto font-mono text-xs">
            {QUARANTINE_COMMAND}
          </code>
          <button
            type="button"
            onClick={copyCommand}
            className="shrink-0 cursor-pointer rounded-full border border-white/15 bg-white/10 px-3 py-1 text-xs font-medium text-white transition hover:bg-white/20"
          >
            {copied ? "Copied" : "Copy"}
          </button>
          <span role="status" aria-live="polite" className="sr-only">
            {copied ? "Command copied to clipboard" : ""}
          </span>
        </div>
      </details>
    </div>
  );

  if (compact) {
    return <div className="pt-3">{stepsContent}</div>;
  }

  return (
    <div className="rounded-2xl border border-black/8 bg-white p-6 shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
      <div className="grid gap-6 md:grid-cols-[1fr_auto] md:items-center">
        {stepsContent}
        <div className="flex justify-center md:justify-end">
          <MacOSAlert
            title="Allow Warmth in Privacy & Security"
            description="After dragging Warmth.app to Applications, macOS asks you to approve it once. Open Privacy & Security, scroll to Security, and click Open Anyway."
            statusMessage={copied ? "Terminal command copied to clipboard" : ""}
            actions={[
              {
                label: "Open Privacy & Security",
                variant: "primary",
                href: PRIVACY_SECURITY_SETTINGS_URL,
              },
              {
                label: copied
                  ? "Copied Terminal Command"
                  : "Copy Terminal Command",
                variant: "secondary",
                onClick: copyCommand,
              },
            ]}
          />
        </div>
      </div>
    </div>
  );
}
