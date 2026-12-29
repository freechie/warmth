import type { Metadata } from "next";
import Link from "next/link";
import { ActivatedClient } from "@/components/ActivatedClient";
import { ThemeToggle } from "@/components/ThemeToggle";

export const metadata: Metadata = {
  title: "Activate Warmth Pro",
  description: "Activate your Warmth Pro license on macOS.",
  robots: { index: false, follow: false },
};

export default function ActivatedPage() {
  return (
    <div className="min-h-screen bg-[#f5f5f7] text-[#1d1d1f] dark:bg-[#1c1c1e] dark:text-[#f5f5f7]">
      <a
        href="#main-content"
        className="sr-only focus:not-sr-only focus:fixed focus:top-3 focus:left-3 focus:z-50 focus:rounded-full focus:bg-[#0071e3] focus:px-4 focus:py-2 focus:text-sm focus:font-medium focus:text-white focus:shadow-lg"
      >
        Skip to main content
      </a>
      <header className="sticky top-0 z-30 border-b border-black/8 bg-[#f5f5f7]/80 backdrop-blur-xl dark:border-white/10 dark:bg-[#1c1c1e]/80">
        <div className="mx-auto flex max-w-3xl items-center justify-between px-6 py-3.5">
          <Link
            href="/"
            className="flex items-center gap-2 font-semibold tracking-tight"
          >
            <span
              className="inline-block h-2.5 w-2.5 rounded-full bg-amber-500 shadow-[0_0_8px_rgba(245,158,11,0.7)]"
              aria-hidden="true"
            />
            <span>Warmth</span>
          </Link>
          <ThemeToggle />
        </div>
      </header>

      <main id="main-content" tabIndex={-1} className="mx-auto max-w-3xl px-6 py-16 outline-none">
        <div className="rounded-2xl border border-black/8 bg-white p-8 shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
          <ActivatedClient />
        </div>
      </main>
    </div>
  );
}
