#!/usr/bin/env node
// Generates "## What's Changed", "## Contributors", and "**Full Changelog**"
// for a release tag. Prefers GitHub's PR-based release notes when merged PRs
// exist, and falls back to direct commit history so pushes to main always get
// a changelog and contributors list.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

function argValue(flag, fallback = "") {
  const idx = process.argv.indexOf(flag);
  return idx >= 0 && idx + 1 < process.argv.length ? process.argv[idx + 1] : fallback;
}

function git(args) {
  return execFileSync("git", args, { encoding: "utf8" }).trim();
}

function tryGit(args) {
  try {
    return git(args);
  } catch {
    return "";
  }
}

function previousTagFor(tag) {
  const described = tryGit(["describe", "--tags", "--abbrev=0", "--match", "v*", `${tag}^`]);
  if (described && described !== tag) {
    return described;
  }
  const tags = tryGit(["tag", "--list", "v*", "--sort=-version:refname"])
    .split(/\r?\n/)
    .filter(Boolean);
  const idx = tags.indexOf(tag);
  if (idx >= 0 && idx + 1 < tags.length) {
    return tags[idx + 1];
  }
  return "";
}

function authorHandle(name, email) {
  const noreply = /^(?:[0-9]+\+)?([A-Za-z0-9-]+)@users\.noreply\.github\.com$/i.exec(email || "");
  if (noreply) {
    return `@${noreply[1]}`;
  }
  return name || "unknown";
}

function parseCommits(range) {
  const format = "%h%x1f%s%x1f%an%x1f%ae";
  const raw = tryGit(["log", "--no-merges", "--reverse", `--format=${format}`, range]);
  if (!raw) {
    return [];
  }
  const commits = [];
  for (const line of raw.split(/\r?\n/)) {
    if (!line) continue;
    const [sha, subject, name, email] = line.split("\x1f");
    if (!sha || !subject) continue;
    if (/^Release v[0-9]/i.test(subject.trim())) continue;
    commits.push({
      sha,
      subject: subject.trim(),
      author: authorHandle(name?.trim(), email?.trim()),
    });
  }
  return commits;
}

const tag = argValue("--tag") || process.env.GITHUB_REF_NAME || "";
const repo = argValue("--repo") || process.env.GITHUB_REPOSITORY || "freechie/warmth";
const prevTag = argValue("--prev-tag") || (tag ? previousTagFor(tag) : "");
const prNotesPath = argValue("--pr-notes-file");

if (!tag) {
  console.error("usage: node scripts/release-notes.mjs --tag <vX.Y.Z> [--repo owner/repo] [--prev-tag vA.B.C] [--pr-notes-file path]");
  process.exit(2);
}

let prNotes = "";
if (prNotesPath) {
  try {
    prNotes = readFileSync(prNotesPath, "utf8").trim();
  } catch {}
}

const range = prevTag ? `${prevTag}..${tag}` : tag;
const commits = parseCommits(range);
const contributors = [...new Set(commits.map((c) => c.author))];

const sections = [];

if (prNotes.includes("## What's Changed")) {
  // Keep GitHub's native PR changelog (strip trailing Full Changelog so we emit it cleanly at the end).
  const withoutCompare = prNotes.replace(/\n*\*\*Full Changelog\*\*:.*$/s, "").trim();
  sections.push(withoutCompare);
} else if (commits.length > 0) {
  const lines = ["## What's Changed"];
  for (const c of commits) {
    lines.push(`* ${c.subject} by ${c.author} in https://github.com/${repo}/commit/${c.sha}`);
  }
  sections.push(lines.join("\n"));
}

if (contributors.length > 0 && !prNotes.includes("## Contributors") && !prNotes.includes("## New Contributors")) {
  sections.push(["## Contributors", ...contributors.map((who) => `* ${who}`)].join("\n"));
}

if (prevTag) {
  sections.push(`**Full Changelog**: https://github.com/${repo}/compare/${prevTag}...${tag}`);
}

if (sections.length > 0) {
  process.stdout.write(`${sections.join("\n\n")}\n`);
}
