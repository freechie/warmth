import Link from "next/link";

export default function NotFound() {
  return (
    <main className="flex min-h-screen items-center justify-center bg-[#f5f5f7] px-6 text-[#1d1d1f] dark:bg-[#1c1c1e] dark:text-[#f5f5f7]">
      <div className="w-full max-w-md rounded-2xl border border-black/8 bg-white p-8 text-center shadow-sm dark:border-white/10 dark:bg-[#2c2c2e]">
        <p className="text-xs font-semibold uppercase tracking-wider text-[#b45309] dark:text-amber-400">
          404
        </p>
        <h1 className="mt-2 text-2xl font-semibold tracking-tight">
          Page not found
        </h1>
        <p className="mt-2 text-sm text-black/65 dark:text-white/65">
          The page you are looking for doesn&apos;t exist or has moved.
        </p>
        <Link
          href="/"
          className="mt-6 inline-block rounded-full bg-[#1d1d1f] px-5 py-2 text-sm font-medium text-white transition hover:bg-black/85 dark:bg-white dark:text-[#1d1d1f] dark:hover:bg-white/90"
        >
          Back to Warmth
        </Link>
      </div>
    </main>
  );
}
