"use client";

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { DownloadLink } from "@/components/DownloadLink";
import { FirstLaunchGuide } from "@/components/FirstLaunchGuide";
import { SUPPORT_EMAIL, SUPPORT_MAILTO } from "@/lib/links";

function subscribeHash(callback: () => void) {
  window.addEventListener("hashchange", callback);
  return () => window.removeEventListener("hashchange", callback);
}

function getHashSnapshot() {
  return window.location.hash;
}

function getHashServerSnapshot() {
  return "";
}

type ParsedHash =
  | { kind: "code"; code: string }
  | { kind: "status"; status: string }
  | { kind: "empty" };

function parseHash(hash: string): ParsedHash {
  const params = new URLSearchParams(hash.replace(/^#/, ""));
  const code = params.get("code")?.trim().toLowerCase() ?? "";
  if (/^[0-9a-f]{10}$/.test(code)) {
    return { kind: "code", code };
  }
  const status = params.get("status")?.trim().toLowerCase() ?? "";
  if (status) {
    return { kind: "status", status };
  }
  return { kind: "empty" };
}

export function ActivatedClient() {
  const hash = useSyncExternalStore(
    subscribeHash,
    getHashSnapshot,
    getHashServerSnapshot,
  );
  const [copied, setCopied] = useState(false);
  const timerRef = useRef<number | null>(null);
  const parsed = parseHash(hash);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  async function copyCode(code: string) {
    try {
      await navigator.clipboard.writeText(code);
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

  if (parsed.kind === "code") {
    const { code } = parsed;
    return (
      <div className="space-y-6">
        <div>
          <p className="text-xs font-semibold uppercase tracking-wider text-emerald-600 dark:text-emerald-400">
            Payment complete
          </p>
          <h1 className="mt-2 text-3xl font-semibold tracking-tight">
            Warmth Pro is ready.
          </h1>
          <p className="mt-2 text-sm leading-relaxed text-black/65 dark:text-white/65">
            Your one-time license covers up to 3 Macs with no account required.
            Activate this Mac in one click, or paste your code in Warmth.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          <a
            href={`warmth://license?code=${code}`}
            className="rounded-full bg-[#0071e3] px-5 py-2.5 text-sm font-medium text-white shadow-sm transition hover:bg-[#0077ed]"
          >
            Activate in Warmth
          </a>
          <DownloadLink className="rounded-full border border-black/12 bg-white px-5 py-2.5 text-sm font-medium text-[#1d1d1f] transition hover:bg-black/[0.03] dark:border-white/15 dark:bg-white/10 dark:text-white dark:hover:bg-white/15">
            Download Warmth for macOS
          </DownloadLink>
        </div>

        <div className="rounded-2xl border border-black/8 bg-black/[0.02] p-5 dark:border-white/10 dark:bg-white/[0.04]">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div>
              <p className="text-xs font-medium text-black/55 dark:text-white/55">
                Your single-use activation code
              </p>
              <p className="mt-1 font-mono text-2xl font-semibold tracking-widest">
                {code}
              </p>
            </div>
            <button
              type="button"
              onClick={() => copyCode(code)}
              className="cursor-pointer rounded-full border border-black/12 bg-white px-4 py-1.5 text-xs font-medium transition hover:bg-black/[0.04] dark:border-white/15 dark:bg-white/10 dark:hover:bg-white/15"
            >
              {copied ? "Copied" : "Copy code"}
            </button>
            <span role="status" aria-live="polite" className="sr-only">
              {copied ? "Activation code copied to clipboard" : ""}
            </span>
          </div>
          <p className="mt-3 text-xs leading-relaxed text-black/60 dark:text-white/60">
            Open Warmth →{" "}
            <span className="font-medium text-[#1d1d1f] dark:text-white">
              Settings → About
            </span>{" "}
            and paste this code, or run{" "}
            <code className="rounded bg-black/5 px-1.5 py-0.5 font-mono dark:bg-white/10">
              warmth license {code}
            </code>{" "}
            in Terminal.
          </p>
        </div>

        <details className="rounded-2xl border border-black/8 bg-black/[0.02] px-5 py-4 dark:border-white/10 dark:bg-white/[0.04]">
          <summary className="cursor-pointer select-none text-xs font-medium text-[#1d1d1f] dark:text-white">
            Installing Warmth for the first time? Approve once in Privacy &amp;
            Security
          </summary>
          <FirstLaunchGuide compact />
        </details>

        <p className="text-xs text-black/65 dark:text-white/65">
          Keep your Stripe receipt email. Need help activating? Email{" "}
          <a href={SUPPORT_MAILTO} className="underline underline-offset-2">
            {SUPPORT_EMAIL}
          </a>{" "}
          with your receipt and the output of{" "}
          <code className="font-mono">warmth license id</code>.
        </p>
      </div>
    );
  }

  const messages: Record<string, { title: string; body: string }> = {
    claimed: {
      title: "Already activated",
      body: "This purchase has already been activated on a Mac. To add a 2nd or 3rd Mac, open Settings → About on your licensed Mac and click Add a Mac.",
    },
    pending: {
      title: "Payment still processing",
      body: "Stripe has not confirmed this payment yet. Refresh this page in a moment, or check your email for your Stripe receipt.",
    },
    revoked: {
      title: "Purchase refunded or canceled",
      body: "This purchase is no longer active. Contact support if you think this is a mistake.",
    },
    expired: {
      title: "Activation link expired",
      body: "The 24-hour web activation window has passed. Email support with your Stripe receipt and your Mac's install ID (warmth license id) to finish activating.",
    },
  };

  const info =
    parsed.kind === "status" && Object.hasOwn(messages, parsed.status)
      ? messages[parsed.status]
      : {
          title: "Activate Warmth Pro",
          body: "After purchasing Warmth Pro through Stripe Checkout, this page shows your one-click activation link and code.",
        };

  return (
    <div className="space-y-5">
      <h1 className="text-3xl font-semibold tracking-tight">{info.title}</h1>
      <p className="text-sm leading-relaxed text-black/65 dark:text-white/65">
        {info.body}
      </p>
      <div className="flex flex-wrap items-center gap-3">
        <DownloadLink className="rounded-full bg-[#0071e3] px-5 py-2.5 text-sm font-medium text-white shadow-sm transition hover:bg-[#0077ed]">
          Download Warmth
        </DownloadLink>
        <a
          href={SUPPORT_MAILTO}
          className="rounded-full border border-black/12 bg-white px-5 py-2.5 text-sm font-medium text-[#1d1d1f] transition hover:bg-black/[0.03] dark:border-white/15 dark:bg-white/10 dark:text-white dark:hover:bg-white/15"
        >
          Contact Support ({SUPPORT_EMAIL})
        </a>
      </div>
    </div>
  );
}
