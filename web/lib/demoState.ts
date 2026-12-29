"use client";

import { useSyncExternalStore } from "react";

export type ScheduleMode = "off" | "custom" | "sunset";

export interface DemoState {
  warmth: number;
  maxWarmth: number;
  fullAtMinutes: number;
  schedule: ScheduleMode;
  turnOnMinutes: number;
  turnOffMinutes: number;
  isRamping: boolean;
  clockMinutes: number;
}

const INITIAL_STATE: DemoState = {
  warmth: 0,
  maxWarmth: 100,
  fullAtMinutes: 22 * 60,
  schedule: "custom",
  turnOnMinutes: 15 * 60,
  turnOffMinutes: 8 * 60,
  isRamping: false,
  clockMinutes: 22 * 60,
};

let currentState: DemoState = INITIAL_STATE;
const listeners = new Set<() => void>();
let rampFrameId: number | null = null;

function updateState(updater: (prev: DemoState) => DemoState) {
  const next = updater(currentState);
  if (next === currentState) return;
  currentState = next;
  listeners.forEach((listener) => listener());
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function getDemoState(): DemoState {
  return currentState;
}

export function useDemoState(): DemoState {
  return useSyncExternalStore(subscribe, getDemoState, () => INITIAL_STATE);
}

export function stopDemoRamp() {
  if (rampFrameId !== null && typeof window !== "undefined") {
    window.cancelAnimationFrame(rampFrameId);
    rampFrameId = null;
  }
  if (currentState.isRamping) {
    updateState((prev) => ({ ...prev, isRamping: false }));
  }
}

export function startDemoRamp() {
  stopDemoRamp();
  if (typeof window === "undefined") return;

  const schedule: ScheduleMode =
    currentState.schedule === "off" ? "custom" : currentState.schedule;
  const targetWarmth = currentState.maxWarmth;
  const startWarmth =
    currentState.warmth >= targetWarmth ? 0 : currentState.warmth;
  const startClock = currentState.turnOnMinutes;
  const rawEnd = currentState.fullAtMinutes;
  const endClock = rawEnd <= startClock ? rawEnd + 1440 : rawEnd;

  const reducedMotion = window.matchMedia(
    "(prefers-reduced-motion: reduce)",
  ).matches;

  if (reducedMotion) {
    updateState((prev) => ({
      ...prev,
      schedule,
      warmth: targetWarmth,
      clockMinutes: currentState.fullAtMinutes,
      isRamping: false,
    }));
    return;
  }

  updateState((prev) => ({
    ...prev,
    schedule,
    warmth: startWarmth,
    clockMinutes: startClock,
    isRamping: true,
  }));

  const durationMs = 3500;
  const startedAt = performance.now();

  const step = (now: number) => {
    const t = Math.min(1, (now - startedAt) / durationMs);
    const eased = t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
    const nextWarmth = Math.round(
      startWarmth + (targetWarmth - startWarmth) * eased,
    );
    const nextClock =
      Math.round(startClock + (endClock - startClock) * eased) % 1440;

    if (
      nextWarmth !== currentState.warmth ||
      nextClock !== currentState.clockMinutes ||
      t >= 1
    ) {
      updateState((prev) => ({
        ...prev,
        warmth: t >= 1 ? targetWarmth : nextWarmth,
        clockMinutes: t >= 1 ? prev.fullAtMinutes : nextClock,
        isRamping: t < 1,
      }));
    }

    if (t < 1) {
      rampFrameId = window.requestAnimationFrame(step);
    } else {
      rampFrameId = null;
    }
  };

  rampFrameId = window.requestAnimationFrame(step);
}

export function setDemoWarmth(next: number) {
  stopDemoRamp();
  const clamped = Math.max(0, Math.min(100, Math.round(next)));
  updateState((prev) => ({
    ...prev,
    warmth: clamped,
    maxWarmth: clamped > prev.maxWarmth ? clamped : prev.maxWarmth,
  }));
}

export function setDemoMax(next: number) {
  stopDemoRamp();
  const clamped = Math.max(1, Math.min(100, Math.round(next)));
  updateState((prev) => ({
    ...prev,
    maxWarmth: clamped,
    warmth: prev.warmth > clamped ? clamped : prev.warmth,
  }));
}

export function setDemoFullAt(minutes: number) {
  const normalized = ((Math.round(minutes) % 1440) + 1440) % 1440;
  updateState((prev) => ({
    ...prev,
    fullAtMinutes: normalized,
    clockMinutes: prev.isRamping ? prev.clockMinutes : normalized,
  }));
}

export function setDemoSchedule(schedule: ScheduleMode) {
  if (schedule === "off") {
    stopDemoRamp();
  }
  updateState((prev) => ({ ...prev, schedule }));
}

export function setDemoTurnOn(minutes: number) {
  const normalized = ((Math.round(minutes) % 1440) + 1440) % 1440;
  updateState((prev) => ({ ...prev, turnOnMinutes: normalized }));
}

export function setDemoTurnOff(minutes: number) {
  const normalized = ((Math.round(minutes) % 1440) + 1440) % 1440;
  updateState((prev) => ({ ...prev, turnOffMinutes: normalized }));
}

export function formatClock(minutes: number): string {
  const normalized = ((minutes % 1440) + 1440) % 1440;
  const hour24 = Math.floor(normalized / 60);
  const minute = normalized % 60;
  const period = hour24 >= 12 ? "PM" : "AM";
  const hour12 = hour24 % 12 === 0 ? 12 : hour24 % 12;
  return `${hour12}:${String(minute).padStart(2, "0")} ${period}`;
}

export function parseClock(input: string): number | null {
  const trimmed = input.trim().toLowerCase();
  const match = trimmed.match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/);
  if (!match) return null;
  let hour = Number(match[1]);
  const minute = match[2] !== undefined ? Number(match[2]) : 0;
  const meridiem = match[3];
  if (minute < 0 || minute > 59) return null;
  if (meridiem) {
    if (hour < 1 || hour > 12) return null;
    if (meridiem === "am") {
      hour = hour === 12 ? 0 : hour;
    } else {
      hour = hour === 12 ? 12 : hour + 12;
    }
  } else {
    if (hour < 0 || hour > 23) return null;
  }
  return hour * 60 + minute;
}
