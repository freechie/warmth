import type { Metadata } from "next";
import { LegalLayout } from "@/components/LegalLayout";

export const metadata: Metadata = {
  title: "Acknowledgements — Warmth for macOS",
  description: "Credits and third-party services used by Warmth.",
};

export default function AcknowledgementsPage() {
  return (
    <LegalLayout title="Acknowledgements" active="acknowledgements">
      <p>
        Warmth is written by{" "}
        <a
          href="https://johnmolina.vercel.app/"
          target="_blank"
          rel="noopener noreferrer"
          className="text-[#0071e3] hover:underline dark:text-[#2997ff]"
        >
          John Richard Molina
        </a>
        .
      </p>
      <p>
        The menu bar app does not bundle third-party source. The license server
        uses Stripe to process payments.
      </p>
    </LegalLayout>
  );
}
