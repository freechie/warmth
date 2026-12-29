"use client";

import { useRef, useState } from "react";
import { setSiteTheme, useSiteTheme } from "@/components/ThemeToggle";
import {
  formatClock,
  type ScheduleMode,
  setDemoFullAt,
  setDemoMax,
  setDemoSchedule,
  setDemoTurnOff,
  setDemoTurnOn,
  setDemoWarmth,
  startDemoRamp,
  stopDemoRamp,
  useDemoState,
} from "@/lib/demoState";
import {
  CheckIcon,
  ChevronIcon,
  ClockIcon,
  ControlCenterIcon,
  DarkModeIcon,
  SearchIcon,
  StepperChevronIcon,
  SunHorizonIcon,
  SunMaxIcon,
  WifiIcon,
} from "@/components/WarmthDemoIcons";

const MACOS_FONT_STYLE = {
  fontFamily:
    '-apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif',
} as const;

const SLIDER_INPUT_CLASS =
  "h-[6px] w-full cursor-pointer appearance-none rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] focus-visible:ring-offset-1 [&::-webkit-slider-thumb]:h-[14px] [&::-webkit-slider-thumb]:w-[22px] [&::-webkit-slider-thumb]:appearance-none [&::-webkit-slider-thumb]:rounded-full [&::-webkit-slider-thumb]:bg-white [&::-webkit-slider-thumb]:shadow-[0_0.5px_2px_rgba(0,0,0,0.4),0_0_0_0.5px_rgba(0,0,0,0.12)] [&::-moz-range-thumb]:h-[14px] [&::-moz-range-thumb]:w-[22px] [&::-moz-range-thumb]:rounded-full [&::-moz-range-thumb]:border-0 [&::-moz-range-thumb]:bg-white [&::-moz-range-thumb]:shadow-[0_0.5px_2px_rgba(0,0,0,0.4),0_0_0_0.5px_rgba(0,0,0,0.12)]";

function stepMinutes(minutes: number, delta: number): number {
  return (((minutes + delta) % 1440) + 1440) % 1440;
}

function snapMidpoint(raw: number, skipSnap: boolean): number {
  if (skipSnap) return raw;
  return raw >= 48 && raw <= 52 ? 50 : raw;
}

function TimeStepper({
  label,
  minutes,
  onChange,
}: {
  label: string;
  minutes: number;
  onChange: (next: number) => void;
}) {
  return (
    <div role="group" aria-label={label} className="inline-flex items-center gap-[4px]">
      <span
        aria-live="polite"
        aria-atomic="true"
        className="inline-flex h-[22px] items-center rounded-[6px] border border-black/10 bg-black/[0.06] px-[8px] text-[13px] leading-[18px] tabular-nums text-[#1d1d1f] dark:border-white/[0.10] dark:bg-black/35 dark:text-[#f5f5f7]"
      >
        {formatClock(minutes)}
      </span>
      <div className="flex h-[22px] w-[16px] flex-col overflow-hidden rounded-[6px] border border-black/[0.08] bg-black/[0.06] text-black/75 dark:border-white/[0.10] dark:bg-white/[0.12] dark:text-white/85">
        <button
          type="button"
          aria-label={`Increase ${label}`}
          onClick={() => onChange(stepMinutes(minutes, 30))}
          className="flex flex-1 cursor-pointer items-center justify-center transition-colors hover:bg-black/10 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-[#007aff] dark:hover:bg-white/15"
        >
          <StepperChevronIcon direction="up" className="h-[5px] w-[7px]" />
        </button>
        <button
          type="button"
          aria-label={`Decrease ${label}`}
          onClick={() => onChange(stepMinutes(minutes, -30))}
          className="flex flex-1 cursor-pointer items-center justify-center transition-colors hover:bg-black/10 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-[#007aff] dark:hover:bg-white/15"
        >
          <StepperChevronIcon direction="down" className="h-[5px] w-[7px]" />
        </button>
      </div>
    </div>
  );
}

export function WarmthDemo() {
  const {
    warmth,
    maxWarmth,
    fullAtMinutes,
    schedule,
    turnOnMinutes,
    turnOffMinutes,
    isRamping,
    clockMinutes,
  } = useDemoState();
  const [scheduleOpen, setScheduleOpen] = useState(true);
  const [customHoursOpen, setCustomHoursOpen] = useState(false);
  const [maxOpen, setMaxOpen] = useState(true);
  const [appearanceOpen, setAppearanceOpen] = useState(true);
  const previewDark = useSiteTheme();
  const keyboardSliderRef = useRef(false);

  const overlayOpacity = (warmth / 100) * 0.42;
  const maxPct = ((maxWarmth - 1) / 99) * 100;

  const handleWarmthChange = (raw: number) => {
    const next = snapMidpoint(raw, keyboardSliderRef.current);
    setDemoWarmth(next);
  };

  const handleMaxChange = (raw: number) => {
    const nextMax = snapMidpoint(raw, keyboardSliderRef.current);
    setDemoMax(nextMax);
  };

  const handleScheduleClick = (mode: ScheduleMode) => {
    if (mode === "custom" && schedule === "custom") {
      setCustomHoursOpen((prev) => !prev);
      return;
    }
    setDemoSchedule(mode);
    if (mode !== "custom") {
      setCustomHoursOpen(false);
    }
  };

  const popoverSurface =
    "border-black/[0.12] bg-[#f6f6f7]/80 text-[#1d1d1f] shadow-[0_18px_40px_rgba(0,0,0,0.22)] dark:border-white/[0.16] dark:bg-[#252527]/82 dark:text-[#f5f5f7] dark:shadow-[0_20px_48px_rgba(0,0,0,0.65)]";

  const mutedText = "text-black/55 dark:text-white/55";
  const selectedRowBg = "bg-black/[0.08] dark:bg-white/[0.08]";
  const rowHover =
    "hover:bg-[#007aff] hover:text-white dark:hover:bg-[#0a84ff] dark:hover:text-white";
  const wellClass =
    "flex h-[22px] w-[22px] shrink-0 items-center justify-center rounded-full bg-black/[0.10] text-current transition-colors group-hover:bg-white/20 dark:bg-white/[0.12]";

  return (
    <div
      role="region"
      aria-label="Interactive Warmth menu bar preview"
      className="relative mx-auto w-full max-w-md"
    >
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

      <div
        style={MACOS_FONT_STYLE}
        className="relative overflow-hidden rounded-2xl border border-black/12 shadow-lg dark:border-white/15"
      >
        {/* Original abstract silk-ribbon desktop wallpaper (light) */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 dark:hidden"
          style={{
            background:
              "radial-gradient(110% 80% at 15% 15%, #f5efe6 0%, #dfd1bc 42%, #b8a58e 74%, #9aa3b2 100%)",
          }}
        >
          <svg
            viewBox="0 0 480 540"
            preserveAspectRatio="xMidYMid slice"
            className="h-full w-full"
          >
            <defs>
              <linearGradient id="wp-light-a" x1="0%" y1="0%" x2="100%" y2="100%">
                <stop offset="0%" stopColor="#c7a97e" stopOpacity="0.85" />
                <stop offset="50%" stopColor="#f8f4ed" stopOpacity="0.95" />
                <stop offset="100%" stopColor="#8d99ae" stopOpacity="0.6" />
              </linearGradient>
              <linearGradient id="wp-light-b" x1="100%" y1="0%" x2="0%" y2="100%">
                <stop offset="0%" stopColor="#ffffff" stopOpacity="0.9" />
                <stop offset="48%" stopColor="#d9c6ac" stopOpacity="0.7" />
                <stop offset="100%" stopColor="#6c6560" stopOpacity="0.45" />
              </linearGradient>
              <linearGradient id="wp-light-c" x1="0%" y1="100%" x2="100%" y2="0%">
                <stop offset="0%" stopColor="#7a7470" stopOpacity="0.5" />
                <stop offset="55%" stopColor="#ebe3d7" stopOpacity="0.85" />
                <stop offset="100%" stopColor="#ffffff" stopOpacity="0.7" />
              </linearGradient>
            </defs>
            <path
              d="M-40,120 C80,30 220,160 320,60 C400,-20 470,40 520,20 L520,560 L-40,560 Z"
              fill="url(#wp-light-a)"
            />
            <path
              d="M-40,290 C90,190 190,340 310,220 C410,120 460,210 520,170 L520,560 L-40,560 Z"
              fill="url(#wp-light-b)"
            />
            <path
              d="M-40,420 C110,320 250,460 390,330 C450,275 490,320 520,300 L520,560 L-40,560 Z"
              fill="url(#wp-light-c)"
            />
            <path
              d="M-40,290 C90,190 190,340 310,220 C410,120 460,210 520,170"
              fill="none"
              stroke="rgba(255,255,255,0.65)"
              strokeWidth="1.5"
            />
          </svg>
        </div>

        {/* Original abstract silk-ribbon desktop wallpaper (dark) */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 hidden dark:block"
          style={{
            background:
              "radial-gradient(120% 85% at 15% 15%, #2a2d4e 0%, #17192e 48%, #0e1020 82%, #1d203d 100%)",
          }}
        >
          <svg
            viewBox="0 0 480 540"
            preserveAspectRatio="xMidYMid slice"
            className="h-full w-full"
          >
            <defs>
              <linearGradient id="wp-dark-a" x1="0%" y1="0%" x2="100%" y2="100%">
                <stop offset="0%" stopColor="#3e4273" stopOpacity="0.7" />
                <stop offset="52%" stopColor="#1c1f3a" stopOpacity="0.92" />
                <stop offset="100%" stopColor="#0c0e1c" stopOpacity="0.96" />
              </linearGradient>
              <linearGradient id="wp-dark-b" x1="100%" y1="0%" x2="0%" y2="100%">
                <stop offset="0%" stopColor="#5a5f99" stopOpacity="0.5" />
                <stop offset="45%" stopColor="#202340" stopOpacity="0.88" />
                <stop offset="100%" stopColor="#0a0c18" stopOpacity="0.95" />
              </linearGradient>
              <linearGradient id="wp-dark-c" x1="0%" y1="100%" x2="100%" y2="0%">
                <stop offset="0%" stopColor="#121426" stopOpacity="0.95" />
                <stop offset="60%" stopColor="#2c3057" stopOpacity="0.78" />
                <stop offset="100%" stopColor="#656ba6" stopOpacity="0.45" />
              </linearGradient>
            </defs>
            <path
              d="M-40,120 C80,30 220,160 320,60 C400,-20 470,40 520,20 L520,560 L-40,560 Z"
              fill="url(#wp-dark-a)"
            />
            <path
              d="M-40,290 C90,190 190,340 310,220 C410,120 460,210 520,170 L520,560 L-40,560 Z"
              fill="url(#wp-dark-b)"
            />
            <path
              d="M-40,420 C110,320 250,460 390,330 C450,275 490,320 520,300 L520,560 L-40,560 Z"
              fill="url(#wp-dark-c)"
            />
            <path
              d="M-40,290 C90,190 190,340 310,220 C410,120 460,210 520,170"
              fill="none"
              stroke="rgba(165,175,245,0.38)"
              strokeWidth="1.5"
            />
            <path
              d="M-40,420 C110,320 250,460 390,330 C450,275 490,320 520,300"
              fill="none"
              stroke="rgba(140,150,230,0.28)"
              strokeWidth="1.2"
            />
          </svg>
        </div>

        {/* macOS 26/27 Transparent Menu Bar */}
        <div className="relative z-10 flex h-[28px] items-center justify-between bg-white/25 px-3 text-[12px] leading-none text-[#1d1d1f] backdrop-blur-md transition-colors dark:bg-black/20 dark:text-white">
          <div className="flex items-center gap-3">
            <span className="font-semibold">Finder</span>
            <span className="font-medium opacity-90">File</span>
            <span className="hidden font-medium opacity-90 sm:inline">Edit</span>
            <span className="hidden font-medium opacity-90 sm:inline">View</span>
          </div>
          <div className="flex items-center gap-2.5">
            {/* Active Warmth menu bar item */}
            <span className="inline-flex h-[20px] items-center gap-1 rounded-[5px] bg-black/12 px-1.5 backdrop-blur-md dark:bg-white/20">
              <SunHorizonIcon className="h-[15px] w-[15px] text-[#007aff] dark:text-[#0a84ff]" />
              <span className="text-[11px] font-medium tabular-nums">
                {warmth === 0 ? "Off" : `${warmth}%`}
              </span>
            </span>
            <WifiIcon className="h-[13px] w-[13px] opacity-90" />
            <SearchIcon className="h-[11.5px] w-[11.5px] opacity-90" />
            <ControlCenterIcon className="h-[13px] w-[13px] opacity-90" />
            <span className="text-[11.5px] font-medium tabular-nums opacity-95">
              {formatClock(clockMinutes)}
            </span>
          </div>
        </div>

        {/* Popover floating over desktop wallpaper */}
        <div className="relative z-10 px-4 pt-2.5 pb-5 sm:px-5 lg:min-h-[470px]">
          <div
            className={`mx-auto w-full max-w-[300px] rounded-[14px] border px-[14px] pt-[10px] pb-[6px] backdrop-blur-2xl transition-colors ${popoverSurface}`}
          >
            {/* Header Row */}
            <div className="mb-[8px] flex items-baseline justify-between">
              <span className="text-[13px] font-bold leading-[16px]">
                Warmth Pro
              </span>
              <span
                className={`text-[13px] leading-[16px] tabular-nums ${mutedText}`}
              >
                {warmth === 0 ? "Off" : `${warmth}%`}
              </span>
            </div>

            {/* Color Temperature Slider */}
            <div className="mb-[10px]">
              <div className="flex items-center gap-[8px]">
                <span
                  className={`flex h-[18px] w-[18px] shrink-0 items-center justify-center ${mutedText}`}
                >
                  <SunMaxIcon className="h-[15px] w-[15px]" />
                </span>
                <div className="relative flex flex-1 flex-col pt-[4px]">
                  <input
                    id="warmth-slider"
                    aria-label="Color temperature"
                    aria-valuetext={warmth === 0 ? "Off" : `${warmth}%`}
                    type="range"
                    min={0}
                    max={100}
                    value={warmth}
                    onPointerDown={() => {
                      keyboardSliderRef.current = false;
                    }}
                    onKeyDown={() => {
                      keyboardSliderRef.current = true;
                    }}
                    onChange={(e) => handleWarmthChange(Number(e.target.value))}
                    style={{
                      background: `linear-gradient(to right, var(--demo-slider-fill) 0%, var(--demo-slider-fill) ${warmth}%, var(--demo-slider-rest) ${warmth}%, var(--demo-slider-rest) 100%)`,
                    }}
                    className={SLIDER_INPUT_CLASS}
                  />
                  <div className="pointer-events-none mt-[2px] flex justify-between px-[10px]">
                    <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                    <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                    <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                  </div>
                </div>
                <span
                  className={`flex h-[18px] w-[18px] shrink-0 items-center justify-center ${mutedText}`}
                >
                  <SunHorizonIcon filled className="h-[15px] w-[15px]" />
                </span>
              </div>
              <div
                className={`mt-[2px] flex justify-between px-[26px] text-[11px] leading-[13px] ${mutedText}`}
              >
                <span>Less Warm</span>
                <span>More Warm</span>
              </div>
            </div>

            {/* Schedule Section */}
            <div>
              <button
                type="button"
                onClick={() => setScheduleOpen((prev) => !prev)}
                className="flex w-full cursor-pointer items-center justify-between text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] rounded-[4px]"
                aria-expanded={scheduleOpen}
                aria-controls="demo-schedule-panel"
              >
                <span className="text-[13px] font-bold leading-[16px]">
                  Schedule
                </span>
                <ChevronIcon
                  open={scheduleOpen}
                  className={`h-[12px] w-[12px] shrink-0 ${mutedText}`}
                />
              </button>

              {scheduleOpen && (
                <div id="demo-schedule-panel" className="mt-[2px] flex flex-col">
                  {/* Off */}
                  <button
                    type="button"
                    aria-pressed={schedule === "off"}
                    onClick={() => handleScheduleClick("off")}
                    className={`group flex h-[30px] w-full cursor-pointer items-center gap-[8px] rounded-[6px] px-[2px] text-left text-[13px] leading-[16px] transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] ${rowHover} ${
                      schedule === "off" ? selectedRowBg : ""
                    }`}
                  >
                    <span className="flex h-[16px] w-[16px] shrink-0 items-center justify-center">
                      {schedule === "off" && (
                        <CheckIcon className="h-[11px] w-[11px]" />
                      )}
                    </span>
                    <span className={wellClass}>
                      <SunMaxIcon className="h-[13px] w-[13px]" />
                    </span>
                    <span>Off</span>
                  </button>

                  {/* Custom */}
                  <button
                    type="button"
                    aria-pressed={schedule === "custom"}
                    aria-expanded={schedule === "custom" && customHoursOpen}
                    aria-controls="demo-custom-hours"
                    onClick={() => handleScheduleClick("custom")}
                    className={`group flex h-[30px] w-full cursor-pointer items-center gap-[8px] rounded-[6px] px-[2px] text-left text-[13px] leading-[16px] transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] ${rowHover} ${
                      schedule === "custom" ? selectedRowBg : ""
                    }`}
                  >
                    <span className="flex h-[16px] w-[16px] shrink-0 items-center justify-center">
                      {schedule === "custom" && (
                        <CheckIcon className="h-[11px] w-[11px]" />
                      )}
                    </span>
                    <span className={wellClass}>
                      <ClockIcon className="h-[13px] w-[13px]" />
                    </span>
                    <span className="flex min-w-0 flex-1 items-baseline gap-[8px]">
                      <span className="shrink-0">Custom</span>
                      <span
                        className={`truncate text-[11px] tabular-nums group-hover:text-white/85 ${mutedText}`}
                      >
                        {formatClock(turnOnMinutes)} –{" "}
                        {formatClock(turnOffMinutes)}
                      </span>
                    </span>
                    <ChevronIcon
                      open={schedule === "custom" && customHoursOpen}
                      className={`h-[12px] w-[12px] shrink-0 group-hover:text-white ${mutedText}`}
                    />
                  </button>

                  {schedule === "custom" && customHoursOpen && (
                    <div id="demo-custom-hours" className="flex flex-col gap-[4px] pt-[2px] pb-[4px] pl-[36px]">
                      <div className="flex items-center gap-[8px]">
                        <span className="text-[13px] font-semibold leading-[16px]">
                          Turn On
                        </span>
                        <TimeStepper
                          label="Turn On"
                          minutes={turnOnMinutes}
                          onChange={setDemoTurnOn}
                        />
                      </div>
                      <div className="flex items-center gap-[8px]">
                        <span className="text-[13px] font-semibold leading-[16px]">
                          Turn Off
                        </span>
                        <TimeStepper
                          label="Turn Off"
                          minutes={turnOffMinutes}
                          onChange={setDemoTurnOff}
                        />
                      </div>
                    </div>
                  )}

                  {/* Sunset to Sunrise */}
                  <button
                    type="button"
                    aria-pressed={schedule === "sunset"}
                    onClick={() => handleScheduleClick("sunset")}
                    className={`group flex h-[30px] w-full cursor-pointer items-center gap-[8px] rounded-[6px] px-[2px] text-left text-[13px] leading-[16px] transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] ${rowHover} ${
                      schedule === "sunset" ? selectedRowBg : ""
                    }`}
                  >
                    <span className="flex h-[16px] w-[16px] shrink-0 items-center justify-center">
                      {schedule === "sunset" && (
                        <CheckIcon className="h-[11px] w-[11px]" />
                      )}
                    </span>
                    <span className={wellClass}>
                      <SunHorizonIcon className="h-[13px] w-[13px]" />
                    </span>
                    <span>Sunset to Sunrise</span>
                  </button>
                </div>
              )}
            </div>

            <div className="my-[10px] h-[1px] w-full bg-black/10 dark:bg-white/10" />

            {/* Max Section */}
            <div>
              <button
                type="button"
                onClick={() => setMaxOpen((prev) => !prev)}
                className="flex w-full cursor-pointer items-center justify-between rounded-[4px] text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff]"
                aria-expanded={maxOpen}
                aria-controls="demo-max-panel"
              >
                <span className="text-[13px] font-bold leading-[16px]">Max</span>
                <span className="flex items-center gap-[6px]">
                  <span className="text-[13px] leading-[16px] tabular-nums text-[#1d1d1f] dark:text-[#f5f5f7]">
                    {maxWarmth}%
                  </span>
                  <ChevronIcon
                    open={maxOpen}
                    className={`h-[12px] w-[12px] shrink-0 ${mutedText}`}
                  />
                </span>
              </button>

              {maxOpen && (
                <div id="demo-max-panel" className="flex flex-col gap-[10px] pt-[8px] pb-[2px]">
                  <div className="flex flex-col pt-[4px]">
                    <input
                      id="max-slider"
                      aria-label="Max warmth"
                      aria-valuetext={`${maxWarmth}%`}
                      type="range"
                      min={1}
                      max={100}
                      value={maxWarmth}
                      onPointerDown={() => {
                        keyboardSliderRef.current = false;
                      }}
                      onKeyDown={() => {
                        keyboardSliderRef.current = true;
                      }}
                      onChange={(e) => handleMaxChange(Number(e.target.value))}
                      style={{
                        background: `linear-gradient(to right, var(--demo-slider-fill) 0%, var(--demo-slider-fill) ${maxPct}%, var(--demo-slider-rest) ${maxPct}%, var(--demo-slider-rest) 100%)`,
                      }}
                      className={SLIDER_INPUT_CLASS}
                    />
                    <div className="pointer-events-none mt-[2px] flex justify-between px-[10px]">
                      <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                      <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                      <span className="h-[2.5px] w-[1.5px] rounded-full bg-black/20 dark:bg-white/25" />
                    </div>
                  </div>
                  <div className="flex items-center gap-[8px]">
                    <span
                      className={`text-[13px] font-semibold leading-[16px] ${mutedText}`}
                    >
                      Full at
                    </span>
                    <TimeStepper
                      label="Full at"
                      minutes={fullAtMinutes}
                      onChange={setDemoFullAt}
                    />
                  </div>
                </div>
              )}
            </div>

            <div className="my-[10px] h-[1px] w-full bg-black/10 dark:bg-white/10" />

            {/* Appearance Section */}
            <div>
              <button
                type="button"
                onClick={() => setAppearanceOpen((prev) => !prev)}
                className="flex w-full cursor-pointer items-center justify-between rounded-[4px] text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff]"
                aria-expanded={appearanceOpen}
                aria-controls="demo-appearance-panel"
              >
                <span className="text-[13px] font-bold leading-[16px]">
                  Appearance
                </span>
                <ChevronIcon
                  open={appearanceOpen}
                  className={`h-[12px] w-[12px] shrink-0 ${mutedText}`}
                />
              </button>

              {appearanceOpen && (
                <div id="demo-appearance-panel" className="flex flex-col gap-[6px] pt-[4px]">
                  <button
                    type="button"
                    aria-pressed={previewDark}
                    onClick={() => setSiteTheme(!previewDark)}
                    className={`flex h-[30px] w-full cursor-pointer items-center gap-[8px] rounded-[6px] px-[6px] text-left text-[13px] leading-[16px] transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007aff] ${rowHover} ${
                      previewDark
                        ? "text-[#007aff] dark:text-[#0a84ff]"
                        : "text-[#1d1d1f] dark:text-[#f5f5f7]"
                    }`}
                  >
                    <DarkModeIcon className="h-[14px] w-[14px] shrink-0" />
                    <span>Dark mode</span>
                  </button>
                </div>
              )}
            </div>

            {/* Footer Items */}
            <div className="mt-[8px] mb-[5px] h-[1px] w-full bg-black/10 dark:bg-white/10" />
            <div className="flex flex-col">
              <div
                className={`-mx-[6px] flex h-[24px] items-center rounded-[6px] px-[6px] text-[13px] leading-[16px] text-[#1d1d1f] transition-colors dark:text-[#f5f5f7] ${rowHover}`}
              >
                Settings…
              </div>
              <div
                className={`group -mx-[6px] flex h-[24px] items-center justify-between rounded-[6px] px-[6px] text-[13px] leading-[16px] text-[#1d1d1f] transition-colors dark:text-[#f5f5f7] ${rowHover}`}
              >
                <span>Quit Warmth</span>
                <span className="text-[13px] leading-[16px] text-black/45 group-hover:text-white/85 dark:text-white/45">
                  ⌘Q
                </span>
              </div>
            </div>
          </div>
        </div>
      </div>

      <p className="mt-2.5 flex flex-wrap items-center justify-center gap-x-1.5 gap-y-1 text-center text-[11px] text-black/65 dark:text-white/65">
        <span>Drag the slider to preview warmth</span>
        <span aria-hidden="true">·</span>
        <button
          type="button"
          onClick={() => (isRamping ? stopDemoRamp() : startDemoRamp())}
          className="cursor-pointer font-medium text-[#b45309] underline underline-offset-2 transition hover:text-[#92400e] dark:text-[#ff8a2b] dark:hover:text-[#ffa357]"
        >
          {isRamping ? `Ramping to ${maxWarmth}%… Stop` : "Preview evening ramp"}
        </button>
      </p>
    </div>
  );
}
