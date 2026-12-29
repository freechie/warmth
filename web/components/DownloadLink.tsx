"use client";

import { useEffect, useRef, useState } from "react";
import { MacOSAlertModal } from "@/components/MacOSAlert";
import {
  DOWNLOAD_URL,
  PRIVACY_SECURITY_SETTINGS_URL,
  QUARANTINE_COMMAND,
  safeHttpsUrl,
} from "@/lib/links";

type DownloadLinkProps = {
  className?: string;
  children: React.ReactNode;
  href?: string;
};

export function DownloadLink({
  className,
  children,
  href = DOWNLOAD_URL,
}: DownloadLinkProps) {
  const [open, setOpen] = useState(false);
  const [copied, setCopied] = useState(false);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  function handleClick(event: React.MouseEvent<HTMLAnchorElement>) {
    if (
      !event.metaKey &&
      !event.ctrlKey &&
      !event.shiftKey &&
      !event.altKey &&
      event.button === 0
    ) {
      setOpen(true);
    }
  }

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

  const safeHref = safeHttpsUrl(href);

  return (
    <>
      <a
        href={safeHref}
        target="_blank"
        rel="noopener noreferrer"
        className={className}
        onClick={handleClick}
      >
        {children}
      </a>

      <MacOSAlertModal
        open={open}
        onClose={() => setOpen(false)}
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
            label: copied ? "Copied Terminal Command" : "Copy Terminal Command",
            variant: "secondary",
            onClick: copyCommand,
          },
          {
            label: "Got It",
            variant: "secondary",
            onClick: () => setOpen(false),
          },
        ]}
      />
    </>
  );
}
