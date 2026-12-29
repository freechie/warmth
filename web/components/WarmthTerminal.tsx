"use client";

import { useEffect, useRef, useState } from "react";
import { getCurrentTheme, setSiteTheme } from "@/components/ThemeToggle";
import {
  formatClock,
  getDemoState,
  parseClock,
  setDemoFullAt,
  setDemoMax,
  setDemoSchedule,
  setDemoWarmth,
  startDemoRamp,
} from "@/lib/demoState";

interface TerminalEntry {
  id: number;
  command: string;
  output: string[];
  isError?: boolean;
}

const EXAMPLE_COMMANDS: ReadonlyArray<{ cmd: string; desc: string }> = [
  { cmd: "warmth", desc: "# check current warmth" },
  { cmd: "warmth 40", desc: "# set warmth to 40 and turn on" },
  { cmd: "warmth 0", desc: "# turn Night Shift off" },
  { cmd: "warmth max 60", desc: "# set the ramp's max" },
  { cmd: "warmth ramp 8:30pm", desc: "# reach max at 8:30 PM" },
];

const MAX_INPUT_LENGTH = 80;
const MAX_HISTORY_ENTRIES = 50;

const USAGE_LINE =
  "usage: warmth [0-100 | max 1-100 | ramp 8:30pm | schedule | dark | -h]";

function sanitizeCommand(raw: string): string {
  const sliced = raw.slice(0, MAX_INPUT_LENGTH);
  let out = "";
  for (let i = 0; i < sliced.length; i++) {
    const code = sliced.charCodeAt(i);
    const isControl = code <= 0x1f || code === 0x7f;
    const isBidi =
      (code >= 0x202a && code <= 0x202e) ||
      (code >= 0x2066 && code <= 0x2069);
    if (!isControl && !isBidi) {
      out += sliced[i];
    }
  }
  return out.trim();
}

function formatStatus(): string {
  const { warmth, maxWarmth, fullAtMinutes, isRamping } = getDemoState();
  if (isRamping) {
    return `Warmth is at ${warmth}%, reaching ${maxWarmth}% at ${formatClock(fullAtMinutes)}`;
  }
  if (warmth === 0) {
    return `off, max ${maxWarmth}`;
  }
  if (warmth === maxWarmth) {
    return `Warmth is at ${warmth}%`;
  }
  return `Warmth is at ${warmth}%, max ${maxWarmth}%, Full at ${formatClock(fullAtMinutes)}`;
}

function executeCommand(raw: string): {
  output: string[];
  isError?: boolean;
  clear?: boolean;
} {
  const trimmed = sanitizeCommand(raw);
  if (!trimmed) return { output: [] };
  const parts = trimmed.split(/\s+/);
  const head = parts[0].toLowerCase();

  if (head === "clear") {
    return { output: [], clear: true };
  }

  if (head === "help") {
    return {
      output: [
        "Try: warmth, warmth 40, warmth 0, warmth max 60, warmth ramp 8:30pm",
        "Also: warmth schedule [off|custom|sunset], warmth dark [on|off], clear",
      ],
    };
  }

  if (head !== "warmth") {
    return {
      output: [`zsh: command not found: ${parts[0]}`, "Try 'warmth 40' or 'help'"],
      isError: true,
    };
  }

  if (parts.length === 1) {
    return { output: [formatStatus()] };
  }

  const sub = parts[1].toLowerCase();

  if (sub === "-h" || sub === "--help" || sub === "help") {
    return {
      output: [
        "Usage:",
        "  warmth                 Show current warmth and ramp",
        "  warmth 40              Set warmth to 40 (1-100)",
        "  warmth 0               Turn Night Shift off",
        "  warmth max 60          Set the ramp's max (1-100)",
        "  warmth ramp 8:30pm     Set Full at time (12h or 24h)",
        "  warmth schedule        Show or set off, custom, or sunset",
        "  warmth dark [on|off]   Toggle dark mode",
      ],
    };
  }

  if (parts.length === 2 && /^\d+$/.test(sub)) {
    const value = Number(sub);
    if (value < 0 || value > 100) {
      return { output: [USAGE_LINE], isError: true };
    }
    setDemoWarmth(value);
    return { output: [value === 0 ? "off" : `Warmth is at ${value}%`] };
  }

  if (sub === "max") {
    if (parts.length === 2) {
      return { output: [`max ${getDemoState().maxWarmth}`] };
    }
    if (parts.length === 3 && /^\d+$/.test(parts[2])) {
      const value = Number(parts[2]);
      if (value >= 1 && value <= 100) {
        setDemoMax(value);
        return { output: [`max ${value}`] };
      }
    }
    return { output: ["usage: warmth max 1-100"], isError: true };
  }

  if (sub === "ramp") {
    if (parts.length === 2) {
      const { maxWarmth, fullAtMinutes } = getDemoState();
      startDemoRamp();
      return {
        output: [
          `Ramping to ${maxWarmth}% by ${formatClock(fullAtMinutes)}`,
        ],
      };
    }
    const timeRaw = parts.slice(2).join(" ");
    const minutes = parseClock(timeRaw);
    if (minutes === null) {
      return {
        output: ["usage: warmth ramp 8:30pm (or 20:30)"],
        isError: true,
      };
    }
    setDemoFullAt(minutes);
    const { maxWarmth } = getDemoState();
    startDemoRamp();
    return {
      output: [
        `Full at ${formatClock(minutes)} — ramping to ${maxWarmth}%`,
      ],
    };
  }

  if (sub === "schedule") {
    if (parts.length === 2) {
      return { output: [getDemoState().schedule] };
    }
    const mode = parts[2].toLowerCase();
    if (mode === "off" || mode === "custom" || mode === "sunset") {
      setDemoSchedule(mode);
      return { output: [`schedule ${mode}`] };
    }
    return {
      output: ["usage: warmth schedule [off | custom | sunset]"],
      isError: true,
    };
  }

  if (sub === "dark") {
    if (parts.length === 2) {
      return { output: [getCurrentTheme() ? "dark on" : "dark off"] };
    }
    const arg = parts[2].toLowerCase();
    if (arg === "on" || arg === "off") {
      setSiteTheme(arg === "on");
      return { output: [`dark ${arg}`] };
    }
    return { output: ["usage: warmth dark [on | off]"], isError: true };
  }

  return { output: [USAGE_LINE], isError: true };
}

function RexPrompt() {
  return (
    <span className="shrink-0 select-none whitespace-nowrap" aria-hidden="true">
      <span className="text-[#7ee787]">warmth</span>
      <span className="text-[#a1a0aa]">@</span>
      <span className="text-[#67d5e8]">mac</span>
      <span className="text-[#a1a0aa]">:</span>
      <span className="text-[#8ba4f8]">~/</span>{" "}
      <span className="font-semibold text-[#7ee787]">»</span>
    </span>
  );
}

function RexHeaderIcons() {
  return (
    <div
      className="flex items-center gap-2.5 text-white/45"
      aria-hidden="true"
    >
      {/* Split vertical */}
      <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={1.2} className="h-3.5 w-3.5">
        <rect x="1.5" y="2.25" width="11" height="9.5" rx="1.5" />
        <path d="M7 2.25v9.5" />
      </svg>
      {/* Split horizontal */}
      <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={1.2} className="h-3.5 w-3.5">
        <rect x="1.5" y="2.25" width="11" height="9.5" rx="1.5" />
        <path d="M1.5 7h11" />
      </svg>
      {/* Duplicate */}
      <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={1.2} className="h-3.5 w-3.5">
        <rect x="4.25" y="4.25" width="7.5" height="7.5" rx="1.2" />
        <path d="M9.75 4.25V3a1 1 0 0 0-1-1H3a1 1 0 0 0-1 1v5.75a1 1 0 0 0 1 1h1.25" />
      </svg>
      {/* Expand */}
      <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={1.2} strokeLinecap="round" strokeLinejoin="round" className="h-3.5 w-3.5">
        <path d="M5.5 2.5h-3v3M2.5 2.5l3.5 3.5M8.5 11.5h3v-3M11.5 11.5L8 8" />
      </svg>
      {/* Close */}
      <svg viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={1.3} strokeLinecap="round" className="h-3.5 w-3.5">
        <path d="M3.5 3.5l7 7M10.5 3.5l-7 7" />
      </svg>
    </div>
  );
}

export function WarmthTerminal() {
  const [input, setInput] = useState("");
  const [entries, setEntries] = useState<TerminalEntry[]>([]);
  const [history, setHistory] = useState<string[]>([]);
  const [historyIndex, setHistoryIndex] = useState<number>(-1);
  const nextIdRef = useRef(1);
  const inputRef = useRef<HTMLInputElement>(null);
  const logRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (logRef.current) {
      logRef.current.scrollTop = logRef.current.scrollHeight;
    }
  }, [entries]);

  const runCommand = (raw: string) => {
    const cleaned = sanitizeCommand(raw);
    if (!cleaned) return;
    const result = executeCommand(cleaned);
    setHistory((prev) => [...prev.slice(-(MAX_HISTORY_ENTRIES - 1)), cleaned]);
    setHistoryIndex(-1);
    if (result.clear) {
      setEntries([]);
      return;
    }
    const id = nextIdRef.current++;
    setEntries((prev) => [
      ...prev.slice(-19),
      {
        id,
        command: cleaned,
        output: result.output,
        isError: result.isError,
      },
    ]);
  };

  const handleSubmit = (event: React.FormEvent) => {
    event.preventDefault();
    runCommand(input);
    setInput("");
  };

  const handleKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
    if (event.key === "ArrowUp") {
      if (history.length === 0) return;
      event.preventDefault();
      const nextIndex =
        historyIndex === -1 ? history.length - 1 : Math.max(0, historyIndex - 1);
      setHistoryIndex(nextIndex);
      setInput(history[nextIndex]);
    } else if (event.key === "ArrowDown") {
      if (historyIndex === -1) return;
      event.preventDefault();
      if (historyIndex >= history.length - 1) {
        setHistoryIndex(-1);
        setInput("");
      } else {
        const nextIndex = historyIndex + 1;
        setHistoryIndex(nextIndex);
        setInput(history[nextIndex]);
      }
    }
  };

  return (
    <div
      role="region"
      aria-label="Interactive Warmth CLI terminal"
      onClick={() => inputRef.current?.focus()}
      className="flex cursor-text flex-col overflow-hidden rounded-2xl border border-black/20 bg-[#24242c] text-[#e5e5ea] shadow-xl ring-1 ring-inset ring-white/[0.08] dark:border-white/[0.14] dark:bg-[#161620]"
    >
      <div className="flex items-center justify-between border-b border-white/[0.06] bg-[#2b2b34] px-3.5 py-2 dark:bg-[#1b1b26]">
        <div className="flex items-center gap-1.5 text-xs">
          <svg
            viewBox="0 0 14 14"
            fill="none"
            stroke="currentColor"
            strokeWidth={1.5}
            strokeLinecap="round"
            strokeLinejoin="round"
            className="h-3.5 w-3.5 text-[#d4d3dc]"
            aria-hidden="true"
          >
            <path d="M2.5 4l3.2 3-3.2 3M7.5 10h4" />
          </svg>
          <span className="font-medium text-[#e5e5ea]">zsh</span>
          <span className="text-[#a1a0aa]">~</span>
        </div>
        <RexHeaderIcons />
      </div>

      <div className="flex flex-1 flex-col justify-between p-4 font-mono text-xs leading-relaxed">
        {/* Clickable example commands */}
        <div className="space-y-1">
          {EXAMPLE_COMMANDS.map((item) => (
            <button
              key={item.cmd}
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                runCommand(item.cmd);
                inputRef.current?.focus();
              }}
              className="group grid w-full cursor-pointer grid-cols-[auto_1fr] items-baseline gap-x-4 rounded px-1.5 py-0.5 text-left transition-colors hover:bg-white/[0.07] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#0a84ff]"
            >
              <code className="whitespace-nowrap text-[#f2f2f7] group-hover:text-amber-300">
                {item.cmd}
              </code>
              <span className="truncate text-[#a1a0aa]">{item.desc}</span>
            </button>
          ))}
        </div>

        {/* Live command output */}
        <div
          ref={logRef}
          role="log"
          aria-live="polite"
          aria-label="Terminal output"
          className="mt-3 max-h-36 space-y-2 overflow-y-auto border-t border-white/[0.08] pt-3"
        >
          {entries.length === 0 ? (
            <p className="text-[#a1a0aa]">
              Click a command above or type one below (e.g.{" "}
              <span className="text-[#f2f2f7]">warmth 40</span>).
            </p>
          ) : (
            entries.map((entry) => (
              <div key={entry.id} className="space-y-0.5">
                <div className="flex items-start gap-2 text-[#f2f2f7]">
                  <RexPrompt />
                  <span className="min-w-0 break-all">{entry.command}</span>
                </div>
                {entry.output.map((line, idx) => (
                  <div
                    key={idx}
                    className={`break-words whitespace-pre-wrap pl-2 ${
                      entry.isError ? "text-rose-300" : "text-amber-300/95"
                    }`}
                  >
                    {line}
                  </div>
                ))}
              </div>
            ))
          )}
        </div>

        {/* Interactive prompt */}
        <form
          onSubmit={handleSubmit}
          onClick={(e) => e.stopPropagation()}
          className="mt-2.5 flex items-center gap-2 border-t border-white/[0.08] pt-2.5"
        >
          <RexPrompt />
          <input
            ref={inputRef}
            type="text"
            maxLength={MAX_INPUT_LENGTH}
            value={input}
            onChange={(e) => setInput(e.target.value)}
            onKeyDown={handleKeyDown}
            aria-label="Try a warmth CLI command"
            placeholder="warmth 40"
            autoComplete="off"
            autoCorrect="off"
            autoCapitalize="off"
            spellCheck={false}
            className="w-full bg-transparent font-mono text-xs text-[#f2f2f7] placeholder:text-white/30 focus:outline-none focus-visible:outline-none"
          />
        </form>
      </div>
    </div>
  );
}
