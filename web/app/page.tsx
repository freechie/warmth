import Link from "next/link";
import { FirstLaunchGuide } from "@/components/FirstLaunchGuide";
import { ThemeToggle } from "@/components/ThemeToggle";
import { WarmthDemo } from "@/components/WarmthDemo";
import {
  DOWNLOAD_URL,
  REPO_URL,
  SUPPORT_EMAIL,
  SUPPORT_MAILTO,
  WEB_CHECKOUT_URL,
} from "@/lib/links";

const PRO_PRICE = process.env.NEXT_PUBLIC_PRO_PRICE?.trim() || "One-time purchase";

export default function Home() {
  return (
    <div className="min-h-screen bg-[#f5f5f7] text-[#1d1d1f] dark:bg-[#1c1c1e] dark:text-[#f5f5f7]">
      {/* Translucent macOS-style Navigation */}
      <header className="sticky top-0 z-30 border-b border-black/8 bg-[#f5f5f7]/80 backdrop-blur-xl dark:border-white/10 dark:bg-[#1c1c1e]/80">
        <div className="mx-auto flex max-w-5xl items-center justify-between px-6 py-3.5">
          <a href="#" className="flex items-center gap-2 font-semibold tracking-tight">
            <span
              className="inline-block h-2.5 w-2.5 rounded-full bg-amber-500 shadow-[0_0_8px_rgba(245,158,11,0.7)]"
              aria-hidden="true"
            />
            <span>Warmth</span>
          </a>

          <nav className="hidden items-center gap-6 text-sm text-black/60 sm:flex dark:text-white/60">
            <a
              href="#features"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Features
            </a>
            <a
              href="#install"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Install
            </a>
            <a
              href="#pro"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Pro
            </a>
            <a
              href="#faq"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              FAQ
            </a>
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

      <main className="mx-auto max-w-5xl px-6">
        {/* Hero */}
        <section className="grid items-start gap-12 py-14 sm:py-20 lg:grid-cols-2">
          <div className="lg:pt-12">
            <p className="mb-3 text-xs font-semibold uppercase tracking-wider text-amber-600 dark:text-amber-400">
              macOS Menu Bar &amp; CLI
            </p>
            <h1 className="text-4xl font-semibold tracking-tight sm:text-5xl">
              Warmth without{" "}
              <span className="text-amber-600 dark:text-amber-400">
                the jump.
              </span>
            </h1>
            <p className="mt-4 max-w-lg text-base leading-relaxed text-black/65 sm:text-lg dark:text-white/65">
              Set your screen warmth from the menu bar or CLI instead of digging
              through System Settings. Choose a maximum warmth and let your
              display ramp up gradually to peak intensity right on time. The
              evening ramp and intensity maximums are available in Warmth Pro.
            </p>

            <div className="mt-7 flex flex-wrap items-center gap-3">
              <a
                href={DOWNLOAD_URL}
                className="rounded-full bg-[#0071e3] px-5 py-2.5 text-sm font-medium text-white shadow-sm transition hover:bg-[#0077ed]"
              >
                Download Free for macOS
              </a>
              <a
                href="#pro"
                className="rounded-full border border-black/12 bg-white px-5 py-2.5 text-sm font-medium text-[#1d1d1f] transition hover:bg-black/[0.03] dark:border-white/15 dark:bg-white/10 dark:text-white dark:hover:bg-white/15"
              >
                Unlock Evening Ramp
              </a>
            </div>
            <p className="mt-3 text-xs text-black/50 dark:text-white/50">
              Free forever for manual control. macOS 15+ (Apple Silicon). Zero
              account required.
            </p>
            <p className="mt-1.5 text-xs text-black/55 dark:text-white/55">
              First launch on macOS?{" "}
              <a
                href="#install"
                className="font-medium text-[#1d1d1f] underline underline-offset-2 transition hover:text-amber-600 dark:text-white dark:hover:text-amber-400"
              >
                Approve once in Privacy &amp; Security →
              </a>
            </p>
          </div>

          <WarmthDemo />
        </section>

        {/* Features: System Settings Card + macOS Terminal */}
        <section
          id="features"
          className="border-t border-black/8 py-14 sm:py-20 dark:border-white/10"
        >
          <div className="mb-8">
            <h2 className="text-2xl font-semibold tracking-tight sm:text-3xl">
              Native in the menu bar. Fast in the terminal.
            </h2>
            <p className="mt-2 text-sm text-black/60 sm:text-base dark:text-white/60">
              Use the live slider when you want a visual control, or script your
              display from any shell.
            </p>
          </div>

          <div className="grid gap-6 md:grid-cols-[1fr_1.15fr]">
            {/* macOS Grouped Settings Card */}
            <div className="overflow-hidden rounded-2xl border border-black/8 bg-white shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
              <div className="border-b border-black/8 px-5 py-3.5 dark:border-white/10">
                <h3 className="text-sm font-semibold">Menu Bar Controls</h3>
              </div>
              <div className="divide-y divide-black/8 text-sm dark:divide-white/10">
                <div className="px-5 py-3.5">
                  <div className="font-medium">Color temperature</div>
                  <p className="mt-0.5 text-xs text-black/60 dark:text-white/60">
                    See the warmth shift as you drag—no waiting for release,
                    with a 50% magnetic stop.
                  </p>
                </div>
                <div className="px-5 py-3.5">
                  <div className="font-medium">Max &amp; Full at</div>
                  <p className="mt-0.5 text-xs text-black/60 dark:text-white/60">
                    Choose your maximum intensity and the exact time warmth
                    reaches full strength—in 12-hour or 24-hour format.
                  </p>
                </div>
                <div className="px-5 py-3.5">
                  <div className="font-medium">Scriptable CLI</div>
                  <p className="mt-0.5 text-xs text-black/60 dark:text-white/60">
                    Drop <code className="font-mono">warmth 40</code> into
                    shell scripts, Raycast, or focus modes.
                  </p>
                </div>
              </div>
            </div>

            {/* macOS Terminal Window */}
            <div className="overflow-hidden rounded-2xl border border-black/10 bg-[#1e1e1e] text-zinc-200 shadow-sm dark:border-white/10">
              <div className="flex items-center gap-2 border-b border-white/10 bg-[#2a2a2c] px-4 py-2.5">
                <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" />
                <span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" />
                <span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
                <span className="ml-2 text-xs text-zinc-400">
                  warmth — zsh
                </span>
              </div>
              <div className="overflow-x-auto p-5 font-mono text-xs leading-relaxed md:overflow-x-visible">
                <div className="grid min-w-max grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 md:min-w-0">
                  <code className="whitespace-nowrap text-zinc-100">
                    warmth
                  </code>
                  <span className="text-zinc-400"># check current warmth</span>
                  <code className="whitespace-nowrap text-zinc-100">
                    warmth 40
                  </code>
                  <span className="text-zinc-400">
                    # set warmth to 40 and turn on
                  </span>
                  <code className="whitespace-nowrap text-zinc-100">
                    warmth 0
                  </code>
                  <span className="text-zinc-400"># turn Night Shift off</span>
                  <code className="whitespace-nowrap text-zinc-100">
                    warmth max 60
                  </code>
                  <span className="text-zinc-400">
                    # set the ramp&apos;s max
                  </span>
                  <code className="whitespace-nowrap text-zinc-100">
                    warmth ramp 8:30pm
                  </code>
                  <span className="text-zinc-400"># reach max at 8:30 PM</span>
                </div>
              </div>
            </div>
          </div>
        </section>

        {/* First-time macOS setup */}
        <section
          id="install"
          className="border-t border-black/8 py-14 sm:py-20 dark:border-white/10"
        >
          <div className="mb-8">
            <h2 className="text-2xl font-semibold tracking-tight sm:text-3xl">
              First-time macOS setup
            </h2>
            <p className="mt-2 max-w-2xl text-sm text-black/60 sm:text-base dark:text-white/60">
              Warmth is independently distributed without Apple notarization
              yet, so macOS asks you to approve it once on first launch.
            </p>
          </div>

          <FirstLaunchGuide />
        </section>

        {/* Free vs Pro */}
        <section
          id="pro"
          className="border-t border-black/8 py-14 sm:py-20 dark:border-white/10"
        >
          <div className="mb-8">
            <h2 className="text-2xl font-semibold tracking-tight sm:text-3xl">
              Set it once. Glide into evening.
            </h2>
            <p className="mt-2 text-sm text-black/60 sm:text-base dark:text-white/60">
              14-day free trial · One-time purchase · Up to 3 Macs · No account · Works offline.
            </p>
          </div>

          <div className="grid gap-6 md:grid-cols-2">
            {/* Free */}
            <div className="flex flex-col justify-between rounded-2xl border border-black/8 bg-white p-6 shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
              <div>
                <div className="text-xs font-semibold uppercase tracking-wider text-black/50 dark:text-white/50">
                  Free
                </div>
                <div className="mt-1 text-3xl font-semibold">$0</div>
                <p className="mt-2 text-sm text-black/60 dark:text-white/60">
                  Everything you need for manual Night Shift control.
                </p>
                <ul className="mt-5 space-y-2 text-sm text-black/80 dark:text-white/80">
                  <li>• Menu bar Color temperature slider (0–100%)</li>
                  <li>• Full CLI control (warmth 40, warmth 0)</li>
                  <li>• Works with your macOS Night Shift schedule</li>
                </ul>
              </div>
              <a
                href={DOWNLOAD_URL}
                className="mt-7 block rounded-full border border-black/12 bg-black/[0.03] px-4 py-2 text-center text-sm font-medium transition hover:bg-black/[0.06] dark:border-white/15 dark:bg-white/10 dark:hover:bg-white/15"
              >
                Download Free
              </a>
            </div>

            {/* Pro */}
            <div className="flex flex-col justify-between rounded-2xl border border-amber-500/35 bg-white p-6 shadow-sm dark:border-amber-400/30 dark:bg-[#2c2c2e]">
              <div>
                <div className="text-xs font-semibold uppercase tracking-wider text-amber-600 dark:text-amber-400">
                  Warmth Pro
                </div>
                <div className="mt-1 text-3xl font-semibold">
                  {PRO_PRICE}
                </div>
                <p className="mt-2 text-sm text-black/60 dark:text-white/60">
                  Gradual evening ramp and custom intensity maximums across up
                  to 3 Macs, verified offline.
                </p>
                <ul className="mt-5 space-y-2 text-sm text-black/80 dark:text-white/80">
                  <li>• 14-day free trial before you buy</li>
                  <li>• Everything in Free</li>
                  <li>
                    • Evening Ramp glides your display to your maximum intensity
                  </li>
                  <li>• Custom Full at time to reach peak warmth (12h or 24h)</li>
                  <li>• Covers up to 3 Macs with a one-time join code</li>
                  <li>• No account, no sign-in, offline license check</li>
                </ul>
              </div>

              {WEB_CHECKOUT_URL ? (
                <div className="mt-7 space-y-2.5">
                  <form
                    method="POST"
                    action={WEB_CHECKOUT_URL}
                    target="_blank"
                  >
                    <button
                      type="submit"
                      className="block w-full cursor-pointer rounded-full bg-amber-500 px-4 py-2.5 text-center text-sm font-medium text-white shadow-sm transition hover:bg-amber-600 dark:bg-amber-500 dark:hover:bg-amber-400 dark:text-[#1c1c1e]"
                    >
                      Buy Warmth Pro ({PRO_PRICE})
                    </button>
                  </form>
                  <p className="text-center text-xs text-black/55 dark:text-white/55">
                    Opens Stripe Checkout in a new tab. You can also buy inside
                    Warmth (Settings → About).
                  </p>
                </div>
              ) : (
                <div className="mt-7 rounded-xl border border-amber-500/20 bg-amber-500/5 p-3.5 text-xs">
                  <p className="font-semibold text-amber-700 dark:text-amber-300">
                    Buy directly inside Warmth
                  </p>
                  <p className="mt-1 text-black/65 dark:text-white/65">
                    Download the app, open{" "}
                    <span className="font-medium text-[#1d1d1f] dark:text-white">
                      Settings → About
                    </span>
                    , and click{" "}
                    <span className="font-medium text-[#1d1d1f] dark:text-white">
                      Buy
                    </span>{" "}
                    (or run{" "}
                    <code className="rounded bg-black/5 px-1 py-0.5 font-mono dark:bg-white/10">
                      warmth buy
                    </code>
                    ).
                  </p>
                </div>
              )}
            </div>
          </div>
        </section>

        {/* FAQ */}
        <section
          id="faq"
          className="border-t border-black/8 py-14 sm:py-20 dark:border-white/10"
        >
          <h2 className="text-2xl font-semibold tracking-tight sm:text-3xl">
            Frequently asked questions
          </h2>

          <div className="mt-7 grid gap-4 md:grid-cols-2">
            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e] md:col-span-2">
              <h3 className="text-sm font-semibold">
                Why not built-in macOS Night Shift?
              </h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                macOS hides the warmth slider inside System Settings and snaps
                to full warmth all at once. Warmth lets you adjust screen warmth
                from the menu bar or CLI, and Warmth Pro adds custom intensity
                maximums that ramp up gradually to peak warmth right on time.
              </p>
            </div>

            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e]">
              <h3 className="text-sm font-semibold">
                How does the 3-Mac license work?
              </h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                There is no account or sign-in. Your paying Mac holds the
                license and can generate a one-time 15-minute code to activate
                up to 2 additional Macs.
              </p>
            </div>

            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e]">
              <h3 className="text-sm font-semibold">
                Does it require an internet connection?
              </h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                During the 14-day free trial, Warmth checks the license server
                for signed server time so the trial stays accurate. After you
                purchase or link another Mac, Warmth verifies your signed
                license token offline.
              </p>
            </div>

            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e]">
              <h3 className="text-sm font-semibold">
                How do I buy Warmth Pro?
              </h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                Download Warmth, open Settings → About, and click Buy—or
                run <code className="font-mono">warmth buy</code> in your
                terminal.
              </p>
            </div>

            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e]">
              <h3 className="text-sm font-semibold">How do I get support?</h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                Email{" "}
                <a
                  href={SUPPORT_MAILTO}
                  className="underline underline-offset-2"
                >
                  {SUPPORT_EMAIL}
                </a>{" "}
                with your receipt and the output of{" "}
                <code className="font-mono">warmth license id</code> from
                your terminal.
              </p>
            </div>
            <div className="rounded-2xl border border-black/8 bg-white p-5 dark:border-white/10 dark:bg-[#2c2c2e] md:col-span-2">
              <h3 className="text-sm font-semibold">
                Why does macOS say it cannot verify Warmth.app?
              </h3>
              <p className="mt-1.5 text-sm leading-relaxed text-black/60 dark:text-white/60">
                Warmth is currently ad-hoc signed rather than Apple-notarized,
                so macOS Gatekeeper blocks the first launch by default. Approve
                it once in{" "}
                <a
                  href="#install"
                  className="font-medium text-[#1d1d1f] underline underline-offset-2 dark:text-white"
                >
                  System Settings → Privacy &amp; Security
                </a>{" "}
                and Warmth opens normally from then on.
              </p>
            </div>
          </div>
        </section>
      </main>

      {/* Footer */}
      <footer className="border-t border-black/8 py-8 text-xs text-black/50 dark:border-white/10 dark:text-white/50">
        <div className="mx-auto flex max-w-5xl flex-col items-start justify-between gap-4 px-6 sm:flex-row sm:items-center">
          <span>Warmth for macOS</span>
          <div className="flex flex-wrap gap-5">
            <a
              href={SUPPORT_MAILTO}
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Support
            </a>
            <a
              href={REPO_URL}
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              GitHub
            </a>
            <Link
              href="/privacy"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Privacy Policy
            </Link>
            <Link
              href="/terms"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Terms of Service
            </Link>
            <Link
              href="/acknowledgements"
              className="transition hover:text-[#1d1d1f] dark:hover:text-white"
            >
              Acknowledgements
            </Link>
          </div>
        </div>
      </footer>
    </div>
  );
}
