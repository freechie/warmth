export function SunMaxIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <circle cx="12" cy="12" r="4" />
      <path d="M12 2.5v2.2M12 19.3v2.2M4.9 4.9l1.6 1.6M17.5 17.5l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.9 19.1l1.6-1.6M17.5 6.5l1.6-1.6" />
    </svg>
  );
}

export function SunHorizonIcon({
  filled = false,
  className = "h-3.5 w-3.5",
}: {
  filled?: boolean;
  className?: string;
}) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <path
        d="M7 15a5 5 0 0 1 10 0"
        fill={filled ? "currentColor" : "none"}
      />
      <path d="M12 5v2.2M5.6 8.6l1.5 1.5M18.4 8.6l-1.5 1.5M3 15h18M6.5 18.5h11" />
    </svg>
  );
}

export function ClockIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <circle cx="12" cy="12" r="8.5" />
      <path d="M12 7.5V12l3 2" />
    </svg>
  );
}

export function ChevronIcon({
  open,
  className = "h-3.5 w-3.5",
}: {
  open: boolean;
  className?: string;
}) {
  return (
    <svg
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.75}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={`${className} transition-transform duration-150 ${
        open ? "rotate-90" : ""
      }`}
      aria-hidden="true"
    >
      <path d="M6 3.5L10.5 8 6 12.5" />
    </svg>
  );
}

export function CheckIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <path d="M3.5 8.5l3 3 6-7" />
    </svg>
  );
}

export function DarkModeIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 20 20"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.6}
      className={className}
      aria-hidden="true"
    >
      <circle cx="10" cy="10" r="7.5" />
      <path d="M10 2.5a7.5 7.5 0 0 0 0 15z" fill="currentColor" stroke="none" />
    </svg>
  );
}

export function StepperChevronIcon({
  direction,
  className = "h-2 w-2",
}: {
  direction: "up" | "down";
  className?: string;
}) {
  return (
    <svg
      viewBox="0 0 10 6"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.6}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      {direction === "up" ? (
        <path d="M1.5 4.75L5 1.25l3.5 3.5" />
      ) : (
        <path d="M1.5 1.25L5 4.75l3.5-3.5" />
      )}
    </svg>
  );
}

export function WifiIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 18 14"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.6}
      strokeLinecap="round"
      className={className}
      aria-hidden="true"
    >
      <path d="M1.8 4.8a10.4 10.4 0 0 1 14.4 0" />
      <path d="M4.6 7.8a6.4 6.4 0 0 1 8.8 0" />
      <path d="M7.3 10.6a2.6 2.6 0 0 1 3.4 0" />
      <circle cx="9" cy="12.6" r="0.9" fill="currentColor" stroke="none" />
    </svg>
  );
}

export function SearchIcon({ className = "h-3 w-3" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.75}
      strokeLinecap="round"
      className={className}
      aria-hidden="true"
    >
      <circle cx="7" cy="7" r="4.5" />
      <path d="M10.4 10.4L14 14" />
    </svg>
  );
}

export function ControlCenterIcon({
  className = "h-3.5 w-3.5",
}: {
  className?: string;
}) {
  return (
    <svg
      viewBox="0 0 18 16"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.3}
      className={className}
      aria-hidden="true"
    >
      <rect x="2" y="1.75" width="14" height="5" rx="2.5" />
      <circle cx="13.5" cy="4.25" r="2.1" fill="currentColor" stroke="none" />
      <rect x="2" y="9.25" width="14" height="5" rx="2.5" />
      <circle cx="4.5" cy="11.75" r="2.1" fill="currentColor" stroke="none" />
    </svg>
  );
}

export function TrueToneIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 20 20"
      fill="currentColor"
      className={className}
      aria-hidden="true"
    >
      <rect x="2.5" y="7.5" width="1.4" height="5" rx="0.7" />
      <rect x="5.2" y="5" width="1.4" height="10" rx="0.7" />
      <rect x="7.9" y="3" width="1.4" height="14" rx="0.7" />
      <rect x="10.6" y="3" width="1.4" height="14" rx="0.7" />
      <rect x="13.3" y="5" width="1.4" height="10" rx="0.7" />
      <rect x="16" y="7.5" width="1.4" height="5" rx="0.7" />
    </svg>
  );
}
