import type { Metadata } from "next";
import { LegalLayout } from "@/components/LegalLayout";

export const metadata: Metadata = {
  title: "Privacy Policy — Warmth for macOS",
  description: "How Warmth handles your data and licensing.",
};

export default function PrivacyPage() {
  return (
    <LegalLayout title="Privacy Policy" active="privacy">
      <p>Warmth has no account.</p>
      <p>
        This Mac keeps an install ID and an install secret in Application
        Support. The license server stores the SHA-256 hash of that secret. It
        does not store the secret.
      </p>
      <p>
        The license server also keeps the install ID, the Stripe customer ID,
        and the license status. A join code for another Mac is
        kept as a hash for 15 minutes.
      </p>
      <p>
        Stripe holds the email and payment method for Warmth Pro. Its payment
        record includes the install ID and the hash of the secret.
      </p>
      <p>
        The app sends the install secret only to its license server. During the
        14-day free trial, it checks the license server for signed server time.
        Checking for updates asks GitHub and sends neither the ID nor the
        secret.
      </p>
      <p>
        Optional anonymous usage stats are off by default. If you turn them on
        in Settings → Privacy, Warmth sends at most one request every 24 hours
        containing only six fields: app version, macOS major version, schedule
        mode, license state (trial, paid, or unlicensed), whether the CLI is
        installed, and whether Night Shift is available. It never sends your
        install ID or install secret, and the server discards IP addresses and
        stores only daily aggregated counts.
      </p>
    </LegalLayout>
  );
}
