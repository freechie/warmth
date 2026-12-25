"use client";

import { useState } from "react";
import { setSiteTheme, useSiteTheme } from "@/components/ThemeToggle";

type ScheduleMode = "off" | "custom" | "sunset";

function SunMaxIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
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

function SunHorizonIcon({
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

function ClockIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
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

function ChevronIcon({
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

function CheckIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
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

function DarkModeIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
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
      <path d="M10 2.5a7.5 7.5 0 0 1 0 15z" fill="currentColor" stroke="none" />
    </svg>
  );
}

function TrueToneIcon({ className = "h-3.5 w-3.5" }: { className?: string }) {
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

export function WarmthDemo() {
  const [warmth, setWarmth] = useState(0);
  const [schedule, setSchedule] = useState<ScheduleMode>("custom");
  const [scheduleOpen, setScheduleOpen] = useState(true);
  const [customHoursOpen, setCustomHoursOpen] = useState(false);
  const [turnOn, setTurnOn] = useState("4:00 PM");
  const [turnOff, setTurnOff] = useState("8:00 AM");
  const [maxOpen, setMaxOpen] = useState(false);
  const [maxWarmth, setMaxWarmth] = useState(100);
  const [fullAt, setFullAt] = useState("8:30 PM");
  const [appearanceOpen, setAppearanceOpen] = useState(true);
  const previewDark = useSiteTheme();
  const [trueTone, setTrueTone] = useState(true);

  const overlayOpacity = (warmth / 100) * 0.42;

  const handleWarmthChange = (next: number) => {
    setWarmth(next);
    if (next > maxWarmth) {
      setMaxWarmth(next);
    }
  };

  const handleMaxChange = (nextMax: number) => {
    setMaxWarmth(nextMax);
    if (warmth > nextMax) {
      setWarmth(nextMax);
    }
  };

  const handleScheduleClick = (mode: ScheduleMode) => {
    if (mode === "custom" && schedule === "custom") {
      setCustomHoursOpen((prev) => !prev);
      return;
    }
    setSchedule(mode);
    if (mode !== "custom") {
      setCustomHoursOpen(false);
    }
  };

  const popoverSurface = previewDark
    ? "border-white/15 bg-[#2c2c2e]/92 text-[#f5f5f7] shadow-black/50"
    : "border-black/10 bg-white/90 text-[#1d1d1f] shadow-black/12";

  const dividerClass = previewDark ? "border-white/12" : "border-black/10";
  const mutedText = previewDark ? "text-white/55" : "text-black/50";
  const wellBg = previewDark
    ? "bg-white/12 text-white/85"
    : "bg-black/[0.08] text-black/75";
  const selectedRowBg = previewDark ? "bg-white/12" : "bg-black/[0.07]";
  const hoverRowBg = previewDark
    ? "hover:bg-white/[0.06]"
    : "hover:bg-black/[0.04]";
  const selectClass = previewDark
    ? "border-white/15 bg-[#3a3a3c] text-[#f5f5f7]"
    : "border-black/10 bg-white text-[#1d1d1f]";

  return (
    <div className="relative mx-auto w-full max-w-md">
      {/* Live warmth preview overlay */}
      <div
        aria-hidden="true"
        className="pointer-events-none fixed inset-0 z-20 transition-opacity duration-150"
        style={{
          backgroundColor: "rgb(255, 147, 41)",
          opacity: overlayOpacity,
          mixBlendMode: "multiply",
        }}
      />

      {/* macOS Menu Bar Strip */}
      <div
        className={`flex items-center justify-between rounded-t-xl border border-b-0 px-3.5 py-1.5 text-[11px] font-medium backdrop-blur-xl transition-colors ${
          previewDark
            ? "border-white/15 bg-[#232325]/90 text-[#f5f5f7]"
            : "border-black/10 bg-white/80 text-[#1d1d1f]"
        }`}
      >
        <div className="flex items-center gap-3 opacity-70">
          <span className="font-semibold"></span>
          <span>Finder</span>
          <span>File</span>
        </div>
        <div className="flex items-center gap-2.5">
          {/* Active Warmth menu bar item */}
          <span
            className={`inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 ${
              previewDark ? "bg-white/15" : "bg-black/10"
            }`}
          >
            <SunHorizonIcon className="h-[18px] w-[18px] text-[#e5484d]" />
            <span className="tabular-nums text-[10px]">
              {warmth === 0 ? "Off" : `${warmth}%`}
            </span>
          </span>
          <span className="inline-flex items-center gap-1 opacity-70">
            <span className="inline-block h-2.5 w-4 rounded-[3px] border border-current p-[1px]">
              <span className="block h-full w-3/4 rounded-[1px] bg-current" />
            </span>
          </span>
          <span className="opacity-70 tabular-nums">8:30 PM</span>
        </div>
      </div>

      {/* macOS Desktop Backdrop + Popover */}
      <div
        className={`relative rounded-b-xl border p-4 transition-colors sm:p-5 lg:min-h-[500px] ${
          previewDark
            ? "border-white/15 bg-gradient-to-b from-white/[0.03] to-black/50"
            : "border-black/10 bg-gradient-to-b from-black/[0.03] to-black/[0.07]"
        }`}
      >
        <div
          className={`mx-auto w-full max-w-[300px] rounded-2xl border p-3.5 shadow-xl backdrop-blur-2xl transition-colors ${popoverSurface}`}
        >
          {/* Night Shift Header */}
          <div className="mb-2 flex items-center justify-between">
            <span className="text-[13px] font-semibold">Warmth</span>
            <span className={`text-[13px] tabular-nums ${mutedText}`}>
              {warmth === 0 ? "Off" : `${warmth}%`}
            </span>
          </div>

          {/* Color Temperature Slider */}
          <div className="mb-3">
            <div className="flex items-center gap-2">
              <SunMaxIcon className={`h-4 w-4 shrink-0 ${mutedText}`} />
              <div className="relative flex flex-1 flex-col">
                <input
                  id="warmth-slider"
                  aria-label="Color temperature"
                  type="range"
                  min={0}
                  max={100}
                  value={warmth}
                  onChange={(e) => handleWarmthChange(Number(e.target.value))}
                  style={{
                    background: `linear-gradient(to right, #007aff 0%, #007aff ${warmth}%, ${
                      previewDark ? "rgba(255,255,255,0.2)" : "rgba(0,0,0,0.15)"
                    } ${warmth}%, ${
                      previewDark ? "rgba(255,255,255,0.2)" : "rgba(0,0,0,0.15)"
                    } 100%)`,
                  }}
                  className="h-1.5 w-full cursor-pointer appearance-none rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] focus-visible:ring-offset-1 [&::-webkit-slider-thumb]:h-4 [&::-webkit-slider-thumb]:w-4 [&::-webkit-slider-thumb]:appearance-none [&::-webkit-slider-thumb]:rounded-full [&::-webkit-slider-thumb]:bg-white [&::-webkit-slider-thumb]:shadow-[0_1px_3px_rgba(0,0,0,0.35)] [&::-moz-range-thumb]:h-4 [&::-moz-range-thumb]:w-4 [&::-moz-range-thumb]:rounded-full [&::-moz-range-thumb]:border-0 [&::-moz-range-thumb]:bg-white [&::-moz-range-thumb]:shadow-[0_1px_3px_rgba(0,0,0,0.35)]"
                />
                <div className="pointer-events-none mt-1 flex justify-between px-1.5">
                  <span
                    className={`h-1 w-[1.5px] rounded-full ${
                      previewDark ? "bg-white/30" : "bg-black/25"
                    }`}
                  />
                  <span
                    className={`h-1 w-[1.5px] rounded-full ${
                      previewDark ? "bg-white/30" : "bg-black/25"
                    }`}
                  />
                  <span
                    className={`h-1 w-[1.5px] rounded-full ${
                      previewDark ? "bg-white/30" : "bg-black/25"
                    }`}
                  />
                </div>
              </div>
              <SunHorizonIcon
                filled
                className={`h-4 w-4 shrink-0 ${mutedText}`}
              />
            </div>
            <div className={`mt-1 flex justify-between px-6 text-[10px] ${mutedText}`}>
              <span>Less Warm</span>
              <span>More Warm</span>
            </div>
          </div>

          {/* Schedule Section */}
          <div className="mb-2">
            <button
              type="button"
              onClick={() => setScheduleOpen((prev) => !prev)}
              className="flex w-full items-center justify-between py-1 text-left"
              aria-expanded={scheduleOpen}
            >
              <span className="text-[13px] font-semibold">Schedule</span>
              <ChevronIcon
                open={scheduleOpen}
                className={`h-3.5 w-3.5 shrink-0 ${mutedText}`}
              />
            </button>

            {scheduleOpen && (
              <div className="mt-1 space-y-0.5">
                {/* Off */}
                <button
                  type="button"
                  aria-pressed={schedule === "off"}
                  onClick={() => handleScheduleClick("off")}
                  className={`flex w-full items-center gap-2 rounded-lg px-1.5 py-1.5 text-left text-[12.5px] transition ${
                    schedule === "off" ? selectedRowBg : hoverRowBg
                  }`}
                >
                  <span className="flex w-3.5 items-center justify-center">
                    {schedule === "off" && <CheckIcon className="h-3 w-3" />}
                  </span>
                  <span
                    className={`flex h-6 w-6 shrink-0 items-center justify-center rounded-full ${wellBg}`}
                  >
                    <SunMaxIcon className="h-3.5 w-3.5" />
                  </span>
                  <span>Off</span>
                </button>

                {/* Custom */}
                <button
                  type="button"
                  aria-pressed={schedule === "custom"}
                  aria-expanded={schedule === "custom" && customHoursOpen}
                  onClick={() => handleScheduleClick("custom")}
                  className={`flex w-full items-center gap-2 rounded-lg px-1.5 py-1.5 text-left text-[12.5px] transition ${
                    schedule === "custom" ? selectedRowBg : hoverRowBg
                  }`}
                >
                  <span className="flex w-3.5 items-center justify-center">
                    {schedule === "custom" && <CheckIcon className="h-3 w-3" />}
                  </span>
                  <span
                    className={`flex h-6 w-6 shrink-0 items-center justify-center rounded-full ${wellBg}`}
                  >
                    <ClockIcon className="h-3.5 w-3.5" />
                  </span>
                  <span className="flex min-w-0 flex-1 items-baseline gap-1.5">
                    <span>Custom</span>
                    <span className={`truncate text-[11px] tabular-nums ${mutedText}`}>
                      {turnOn} – {turnOff}
                    </span>
                  </span>
                  <ChevronIcon
                    open={schedule === "custom" && customHoursOpen}
                    className={`h-3 w-3 shrink-0 ${mutedText}`}
                  />
                </button>

                {schedule === "custom" && customHoursOpen && (
                  <div className="ml-9 space-y-1.5 py-1 pr-1 text-[11px]">
                    <label className="flex items-center justify-between">
                      <span className={mutedText}>Turn On</span>
                      <select
                        value={turnOn}
                        onChange={(e) => setTurnOn(e.target.value)}
                        className={`rounded border px-1.5 py-0.5 text-[11px] outline-none focus:border-[#007aff] ${selectClass}`}
                      >
                        <option value="4:00 PM">4:00 PM</option>
                        <option value="5:00 PM">5:00 PM</option>
                        <option value="6:00 PM">6:00 PM</option>
                        <option value="7:00 PM">7:00 PM</option>
                      </select>
                    </label>
                    <label className="flex items-center justify-between">
                      <span className={mutedText}>Turn Off</span>
                      <select
                        value={turnOff}
                        onChange={(e) => setTurnOff(e.target.value)}
                        className={`rounded border px-1.5 py-0.5 text-[11px] outline-none focus:border-[#007aff] ${selectClass}`}
                      >
                        <option value="6:00 AM">6:00 AM</option>
                        <option value="7:00 AM">7:00 AM</option>
                        <option value="8:00 AM">8:00 AM</option>
                        <option value="9:00 AM">9:00 AM</option>
                      </select>
                    </label>
                  </div>
                )}

                {/* Sunset to Sunrise */}
                <button
                  type="button"
                  aria-pressed={schedule === "sunset"}
                  onClick={() => handleScheduleClick("sunset")}
                  className={`flex w-full items-center gap-2 rounded-lg px-1.5 py-1.5 text-left text-[12.5px] transition ${
                    schedule === "sunset" ? selectedRowBg : hoverRowBg
                  }`}
                >
                  <span className="flex w-3.5 items-center justify-center">
                    {schedule === "sunset" && <CheckIcon className="h-3 w-3" />}
                  </span>
                  <span
                    className={`flex h-6 w-6 shrink-0 items-center justify-center rounded-full ${wellBg}`}
                  >
                    <SunHorizonIcon className="h-3.5 w-3.5" />
                  </span>
                  <span>Sunset to Sunrise</span>
                </button>
              </div>
            )}
          </div>

          {/* Max (Pro) Section */}
          <div className={`border-t pt-2 pb-2 ${dividerClass}`}>
            <button
              type="button"
              onClick={() => setMaxOpen((prev) => !prev)}
              className="flex w-full items-center justify-between py-0.5 text-left"
              aria-expanded={maxOpen}
            >
              <span className="flex items-center gap-2">
                <span className="text-[13px] font-semibold">Max</span>
                <span className="rounded-full bg-[#007aff] px-2 py-0.5 text-[10px] font-bold tracking-wide text-white">
                  PRO
                </span>
              </span>
              <span className={`flex items-center gap-1 text-[12.5px] tabular-nums ${mutedText}`}>
                <span>{maxWarmth}%</span>
                <ChevronIcon open={maxOpen} className="h-3 w-3" />
              </span>
            </button>

            {maxOpen && (
              <div className="mt-2.5 space-y-2.5">
                <input
                  id="max-slider"
                  aria-label="Max warmth"
                  type="range"
                  min={1}
                  max={100}
                  value={maxWarmth}
                  onChange={(e) => handleMaxChange(Number(e.target.value))}
                  style={{
                    background: `linear-gradient(to right, #007aff 0%, #007aff ${maxWarmth}%, ${
                      previewDark ? "rgba(255,255,255,0.2)" : "rgba(0,0,0,0.15)"
                    } ${maxWarmth}%, ${
                      previewDark ? "rgba(255,255,255,0.2)" : "rgba(0,0,0,0.15)"
                    } 100%)`,
                  }}
                  className="h-1.5 w-full cursor-pointer appearance-none rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] focus-visible:ring-offset-1 [&::-webkit-slider-thumb]:h-4 [&::-webkit-slider-thumb]:w-4 [&::-webkit-slider-thumb]:appearance-none [&::-webkit-slider-thumb]:rounded-full [&::-webkit-slider-thumb]:bg-white [&::-webkit-slider-thumb]:shadow-[0_1px_3px_rgba(0,0,0,0.35)] [&::-moz-range-thumb]:h-4 [&::-moz-range-thumb]:w-4 [&::-moz-range-thumb]:rounded-full [&::-moz-range-thumb]:border-0 [&::-moz-range-thumb]:bg-white [&::-moz-range-thumb]:shadow-[0_1px_3px_rgba(0,0,0,0.35)]"
                />
                <div className="flex items-center justify-between text-[12px]">
                  <span className="font-semibold">Full at</span>
                  <select
                    aria-label="Full at time"
                    value={fullAt}
                    onChange={(e) => setFullAt(e.target.value)}
                    className={`rounded-md border px-2 py-0.5 text-[11.5px] outline-none focus:border-[#007aff] ${selectClass}`}
                  >
                    <option value="7:30 PM">7:30 PM</option>
                    <option value="8:30 PM">8:30 PM</option>
                    <option value="9:30 PM">9:30 PM</option>
                    <option value="10:30 PM">10:30 PM</option>
                  </select>
                </div>
              </div>
            )}
          </div>

          {/* Appearance Section */}
          <div className={`border-t pt-2 pb-2 ${dividerClass}`}>
            <button
              type="button"
              onClick={() => setAppearanceOpen((prev) => !prev)}
              className="flex w-full items-center justify-between py-0.5 text-left"
              aria-expanded={appearanceOpen}
            >
              <span className="text-[13px] font-semibold">Appearance</span>
              <ChevronIcon
                open={appearanceOpen}
                className={`h-3.5 w-3.5 shrink-0 ${mutedText}`}
              />
            </button>

            {appearanceOpen && (
              <div className="mt-1 space-y-0.5">
                <button
                  type="button"
                  aria-pressed={previewDark}
                  onClick={() => setSiteTheme(!previewDark)}
                  className={`flex w-full items-center gap-2.5 rounded-lg px-1.5 py-1 text-left text-[12.5px] transition ${hoverRowBg} ${
                    previewDark ? "text-[#0a84ff]" : ""
                  }`}
                >
                  <DarkModeIcon className="h-4 w-4 shrink-0" />
                  <span>Dark mode</span>
                </button>
                <button
                  type="button"
                  aria-pressed={trueTone}
                  onClick={() => setTrueTone((prev) => !prev)}
                  className={`flex w-full items-center gap-2.5 rounded-lg px-1.5 py-1 text-left text-[12.5px] transition ${hoverRowBg} ${
                    trueTone
                      ? previewDark
                        ? "text-[#0a84ff]"
                        : "text-[#007aff]"
                      : ""
                  }`}
                >
                  <TrueToneIcon className="h-4 w-4 shrink-0" />
                  <span>True Tone</span>
                </button>
              </div>
            )}
          </div>

          {/* Footer Items */}
          <div className={`border-t pt-2 text-[12.5px] ${dividerClass}`}>
            <div className="block w-full rounded-lg px-1.5 py-1 text-left opacity-70">
              Settings...
            </div>
            <div className="flex w-full items-center justify-between rounded-lg px-1.5 py-1 text-left opacity-70">
              <span>Quit Warmth</span>
              <span className={`text-[11.5px] ${mutedText}`}>⌘Q</span>
            </div>
          </div>
        </div>
      </div>

      <p className="mt-2.5 text-center text-[11px] text-black/45 dark:text-white/45">
        Drag the slider to preview warmth · Click sections to explore.
      </p>
    </div>
  );
}
