import type { Metadata } from "next";
import { LegalLayout } from "@/components/LegalLayout";

export const metadata: Metadata = {
  title: "Terms of Service — Warmth for macOS",
  description: "License and purchase terms for Warmth and Warmth Pro.",
};

export default function TermsPage() {
  return (
    <LegalLayout title="Terms of Service" active="terms">
      <p>
        The Warmth source is licensed under the Apache License 2.0. Warmth is a
        trademark of John Richard Molina.
      </p>
      <p>
        Warmth Pro is a one-time purchase processed through Stripe. One purchase
        covers up to three Macs. A fourth Mac is refused. Refunds follow the
        paying Mac.
      </p>
    </LegalLayout>
  );
}
