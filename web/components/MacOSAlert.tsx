"use client";

import { useEffect, useId, useRef } from "react";
import { createPortal } from "react-dom";

export type MacOSAlertAction = {
  label: string;
  variant: "primary" | "secondary" | "destructive";
  href?: string;
  onClick?: () => void;
  target?: string;
  rel?: string;
};

type MacOSAlertProps = {
  title: string;
  description: string;
  actions: MacOSAlertAction[];
  titleId?: string;
  descriptionId?: string;
  statusMessage?: string;
  className?: string;
};

const ACTION_BASE =
  "flex h-[28px] w-full cursor-pointer items-center justify-center rounded-full px-[8px] text-center text-[13px] font-medium leading-[16px] transition active:scale-[0.985]";

const ACTION_VARIANTS: Record<MacOSAlertAction["variant"], string> = {
  primary:
    "bg-[#0071e3] text-white hover:bg-[#0062c4] dark:bg-[#0071e3] dark:hover:bg-[#1a84f0]",
  secondary:
    "bg-[#e6e6e6] text-black/85 hover:bg-[#dcdcdc] dark:bg-white/14 dark:text-white/85 dark:hover:bg-white/20",
  destructive:
    "bg-[#d9262a]/18 text-[#b91c1c] hover:bg-[#d9262a]/26 dark:bg-[#ff4747]/23 dark:text-[#ff6b6b] dark:hover:bg-[#ff4747]/30",
};

const FOCUSABLE_SELECTOR =
  'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';

function safeAlertHref(raw?: string): string | undefined {
  if (!raw) return undefined;
  const trimmed = raw.trim();
  if (trimmed.startsWith("/") && !trimmed.startsWith("//")) {
    return trimmed;
  }
  try {
    const parsed = new URL(trimmed);
    if (
      parsed.protocol === "https:" ||
      parsed.protocol === "x-apple.systempreferences:"
    ) {
      return parsed.toString();
    }
  } catch {
    return undefined;
  }
  return undefined;
}

export function MacOSAlert({
  title,
  description,
  actions,
  titleId,
  descriptionId,
  statusMessage,
  className,
}: MacOSAlertProps) {
  return (
    <div
      className={[
        'relative flex w-[260px] max-w-[calc(100vw-2rem)] flex-col items-center gap-[14px] rounded-[34px] px-[16px] pt-[20px] pb-[16px] [font-family:-apple-system,BlinkMacSystemFont,"SF_Pro_Text","SF_Pro",sans-serif]',
        "bg-white/80 backdrop-blur-2xl shadow-[1.25px_0px_0px_-0.75px_#dbdbdb,-1.25px_0px_0px_-0.75px_#dbdbdb,0px_0px_0px_0.5px_#dbdbdb,0px_18px_48px_0px_rgba(0,0,0,0.25),inset_0px_1px_0px_rgba(255,255,255,0.85),inset_0px_-1px_0px_rgba(0,0,0,0.06)]",
        "dark:bg-[#1a1a1a]/92 dark:backdrop-blur-2xl dark:shadow-[1.25px_0px_0px_-0.75px_rgba(255,255,255,0.24),-1.25px_0px_0px_-0.75px_rgba(255,255,255,0.24),0px_0px_0px_0.5px_rgba(255,255,255,0.22),0px_18px_48px_0px_rgba(0,0,0,0.55),inset_0px_1px_0px_rgba(255,255,255,0.12),inset_0px_-1px_0px_rgba(0,0,0,0.4)]",
        className ?? "",
      ].join(" ")}
    >
      <div className="flex w-full flex-col items-start gap-[10px] px-[6px] pb-[2px] text-left [word-break:break-word]">
        <h3
          id={titleId}
          className="w-full text-[13px] font-bold leading-[16px] tracking-[-0.01em] text-black/85 dark:text-white/85"
        >
          {title}
        </h3>
        <p
          id={descriptionId}
          className="w-full text-[11px] font-normal leading-[14px] text-black/85 dark:text-white/85"
        >
          {description}
        </p>
      </div>

      <div className="flex w-full flex-col gap-[6px]">
        {actions.map((action, index) => {
          const classes = `${ACTION_BASE} ${ACTION_VARIANTS[action.variant]}`;
          const safeHref = safeAlertHref(action.href);
          if (safeHref) {
            return (
              <a
                key={`${action.variant}-${index}`}
                href={safeHref}
                target={action.target}
                rel={
                  action.target === "_blank"
                    ? action.rel ?? "noopener noreferrer"
                    : action.rel
                }
                onClick={action.onClick}
                className={classes}
              >
                {action.label}
              </a>
            );
          }
          return (
            <button
              key={`${action.variant}-${index}`}
              type="button"
              onClick={action.onClick}
              className={classes}
            >
              {action.label}
            </button>
          );
        })}
      </div>

      {statusMessage !== undefined ? (
        <span role="status" aria-live="polite" className="sr-only">
          {statusMessage}
        </span>
      ) : null}
    </div>
  );
}

type MacOSAlertModalProps = {
  open: boolean;
  onClose: () => void;
  title: string;
  description: string;
  actions: MacOSAlertAction[];
  statusMessage?: string;
};

export function MacOSAlertModal({
  open,
  onClose,
  title,
  description,
  actions,
  statusMessage,
}: MacOSAlertModalProps) {
  const titleId = useId();
  const descriptionId = useId();
  const dialogRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;

    const previousActive =
      document.activeElement instanceof HTMLElement
        ? document.activeElement
        : null;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";

    const container = dialogRef.current;
    const madeInert: HTMLElement[] = [];
    for (const child of Array.from(document.body.children)) {
      if (
        child instanceof HTMLElement &&
        child !== container &&
        !child.inert
      ) {
        child.inert = true;
        madeInert.push(child);
      }
    }

    const getFocusables = () =>
      container
        ? Array.from(
            container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR),
          )
        : [];

    const initialFocusables = getFocusables();
    (initialFocusables[0] ?? container)?.focus();

    function handleKeyDown(event: KeyboardEvent) {
      if (event.key === "Escape") {
        event.preventDefault();
        onClose();
        return;
      }
      if (event.key === "Tab") {
        const focusables = getFocusables();
        if (focusables.length === 0) {
          event.preventDefault();
          container?.focus();
          return;
        }
        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        const active = document.activeElement;
        if (event.shiftKey) {
          if (active === first || !container?.contains(active)) {
            event.preventDefault();
            last.focus();
          }
        } else if (active === last || !container?.contains(active)) {
          event.preventDefault();
          first.focus();
        }
      }
    }

    window.addEventListener("keydown", handleKeyDown);
    return () => {
      window.removeEventListener("keydown", handleKeyDown);
      document.body.style.overflow = previousOverflow;
      for (const el of madeInert) {
        el.inert = false;
      }
      previousActive?.focus();
    };
  }, [open, onClose]);

  if (!open || typeof document === "undefined") {
    return null;
  }

  return createPortal(
    <div
      ref={dialogRef}
      role="dialog"
      aria-modal="true"
      aria-labelledby={titleId}
      aria-describedby={descriptionId}
      tabIndex={-1}
      onClick={(event) => {
        if (event.target === event.currentTarget) {
          onClose();
        }
      }}
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#ababab]/60 p-4 backdrop-blur-[2px] outline-none dark:bg-black/55"
    >
      <MacOSAlert
        title={title}
        description={description}
        actions={actions}
        titleId={titleId}
        descriptionId={descriptionId}
        statusMessage={statusMessage}
      />
    </div>,
    document.body,
  );
}
