import Link from "next/link";
import { REPO_URL, SUPPORT_MAILTO } from "@/lib/links";
import { ThemeToggle } from "@/components/ThemeToggle";
import { DOWNLOAD_URL } from "@/lib/links";

type LegalPage = "privacy" | "terms" | "acknowledgements";

export function LegalLayout({
  title,
  subtitle,
  active,
  children,
}: {
  title: string;
  subtitle?: string;
  active: LegalPage;
  children: React.ReactNode;
}) {
  const linkClass = (page: LegalPage) =>
    page === active
      ? "font-medium text-[#1d1d1f] dark:text-white"
      : "transition hover:text-[#1d1d1f] dark:hover:text-white";

  return (
    <div className="flex min-h-screen flex-col bg-[#f5f5f7] text-[#1d1d1f] dark:bg-[#1c1c1e] dark:text-[#f5f5f7]">
      <a
        href="#main-content"
        className="sr-only focus:not-sr-only focus:fixed focus:top-3 focus:left-3 focus:z-50 focus:rounded-full focus:bg-[#0071e3] focus:px-4 focus:py-2 focus:text-sm focus:font-medium focus:text-white focus:shadow-lg"
      >
        Skip to main content
      </a>
      {/* Translucent macOS-style Navigation */}
      <header className="sticky top-0 z-30 border-b border-black/8 bg-[#f5f5f7]/80 backdrop-blur-xl dark:border-white/10 dark:bg-[#1c1c1e]/80">
        <div className="mx-auto flex max-w-5xl items-center justify-between px-6 py-3.5">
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

          <nav aria-label="Primary" className="hidden items-center gap-6 text-sm text-black/60 sm:flex dark:text-white/60">
            <Link
              href="/#features"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Features
            </Link>
            <Link
              href="/#pro"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Pro
            </Link>
            <Link
              href="/#faq"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              FAQ
            </Link>
          </nav>

          <div className="flex items-center gap-2.5">
            <ThemeToggle />
            <a
              href={DOWNLOAD_URL}
              className="rounded-full bg-[#0071e3] px-4 py-1.5 text-xs font-medium text-white transition hover:bg-[#0077ed]"
            >
              Download
            </a>
          </div>
        </div>
      </header>

      <main id="main-content" tabIndex={-1} className="mx-auto w-full max-w-3xl flex-1 px-6 py-14 outline-none sm:py-20">
        <Link
          href="/"
          className="inline-flex items-center gap-1.5 text-xs font-medium text-black/55 transition hover:text-[#1d1d1f] dark:text-white/55 dark:hover:text-white"
        >
          <span aria-hidden="true">←</span>
          <span>Back to Warmth</span>
        </Link>

        <h1 className="mt-4 text-3xl font-semibold tracking-tight sm:text-4xl">
          {title}
        </h1>
        {subtitle && (
          <p className="mt-2 text-sm text-black/60 sm:text-base dark:text-white/60">
            {subtitle}
          </p>
        )}

        <div className="mt-8 space-y-4 rounded-2xl border border-black/8 bg-white p-6 text-sm leading-relaxed text-black/75 shadow-sm sm:p-8 sm:text-base dark:border-white/10 dark:bg-[#2c2c2e] dark:text-white/75">
          {children}
        </div>
      </main>

      {/* Footer */}
      <footer className="border-t border-black/8 py-8 text-xs text-black/65 dark:border-white/10 dark:text-white/65">
        <div className="mx-auto flex max-w-5xl flex-col items-start justify-between gap-4 px-6 sm:flex-row sm:items-center">
          <span>Warmth for macOS</span>
          <div className="flex flex-wrap gap-5">
            <a
              href={REPO_URL}
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              GitHub
            </a>
            <a
              href={SUPPORT_MAILTO}
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Support
            </a>
            <Link
              href="/privacy"
              aria-current={active === "privacy" ? "page" : undefined}
              className={linkClass("privacy")}
            >
              Privacy Policy
            </Link>
            <Link
              href="/terms"
              aria-current={active === "terms" ? "page" : undefined}
              className={linkClass("terms")}
            >
              Terms of Service
            </Link>
            <Link
              href="/acknowledgements"
              aria-current={active === "acknowledgements" ? "page" : undefined}
              className={linkClass("acknowledgements")}
            >
              Acknowledgements
            </Link>
          </div>
        </div>
      </footer>
    </div>
  );
}
