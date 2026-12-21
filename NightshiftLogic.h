// Copyright 2026 John Richard Molina
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
// implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// Pure logic the daemon uses, kept free of AppKit and globals so the
// unit tests can call it. Plain C: tests/logic.m builds on macOS and Linux.

#ifndef NIGHTSHIFT_LOGIC_H
#define NIGHTSHIFT_LOGIC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// MARK: Evening ramp

// 1 in the first half of the glide, 2 in the second, 3 once it has arrived.
int nsGlideStage(int fromMinute, int toMinute, int now);
// Where a glide that starts now should end: Full at when it comes before the
// schedule ends, else glideMinutes from now, never past the schedule's end.
int nsGlideEnd(int now, int scheduleEnd, int fullAt, int glideMinutes);
// clock falls inside the schedule, its end included.
bool nsClockInSchedule(int start, int end, int clock);
// clock comes after now and no later than the next turn-on.
bool nsAheadOfTurnOn(int now, int start, int clock);
// The climax an evening uses: the saved clock when it is inside the
// schedule, otherwise 8 hours after now when that still falls in the
// schedule, otherwise the schedule's end. -1 for an empty schedule.
int nsDefaultFullAt(int start, int end, int rampClock, int now);

// Hotkey id 1 lowers Night Shift intensity, id 2 raises it.
// 0 is any other id. The chord is a Carbon hotkey, which does not repeat,
// so a hold repeats on a timer.
int nsCommandWarmthDirection(unsigned hotKeyID);
// Seconds between hold repeats. Never faster than 0.02s, so a hold cannot
// spin the run loop if the system repeat interval is tiny.
double nsCommandWarmthRepeatGap(double seconds);
// While the menu is open, macOS holds the warmth hotkeys' Carbon events and
// delivers them all when it closes, so the app polls the keys itself.
// true when keyDown and the held modifiers (the kNSHotKey bits below) are
// exactly the shortcut's.
bool nsShortcutHeld(unsigned modifiers, bool keyDown, unsigned heldModifiers);
// true for a hotkey event pressed while the menu was open, when the menu's
// own key reading handled that key (polled), so the held event is a double.
// Unpolled keys (say, no Input Monitoring) keep their held events. Times
// share one clock; openedAt < 0 is never opened, closedAt < openedAt is
// still open.
bool nsHotKeyDuringMenu(double eventTime, double openedAt, double closedAt, bool polled);

// The warmth hotkeys, as RegisterEventHotKey takes them. The values are
// Carbon's (kVK_ANSI_Minus / kVK_ANSI_Equal, cmdKey, shiftKey, optionKey,
// controlKey). This file stays plain C; values match Carbon's constants.
enum {
  kNSKeyCodeMinus = 0x1B,
  kNSKeyCodeEqual = 0x18,
  kNSHotKeyCommand = 1 << 8,
  kNSHotKeyShift = 1 << 9,
  kNSHotKeyOption = 1 << 11,
  kNSHotKeyControl = 1 << 12,
};
// One warmth shortcut. name is UTF-8 for Settings and notices: the modifier
// glyphs in Apple's order (⌃⌥⇧⌘) and then the key's label.
typedef struct {
  unsigned keyCode;
  unsigned modifiers;
  char key[12];   // the key's label alone, as saved
  char name[40];  // modifiers and key, as shown
} NSShortcut;
// id 1 lowers warmth (default ⌃⌥⌘−), id 2 raises it (default ⌃⌥⌘=).
// false and an all-zero shortcut for any other id.
bool nsShortcutDefault(unsigned hotKeyID, NSShortcut *out);
// A shortcut Nightshift will register: a key code below 128, only the four
// modifiers above, and at least two of ⌃, ⌥ and ⌘ for every key but
// F1...F12, which need one. ⇧ never counts. A lone ⌘, ⌥ or ⌃ with a letter,
// digit, arrow, Space, Return or punctuation, even with ⇧, would take ⌘Q,
// ⌘⇧Z, ⌥E, ⌃C, ⌃D, ⌃A and the like from every app and from Terminal.
bool nsShortcutAllowed(unsigned keyCode, unsigned modifiers);
// The label for keys whose typed character is not one (F1...F12, arrows,
// Space, Return, Tab, Delete, Escape, and − for kNSKeyCodeMinus), else NULL.
const char *nsShortcutKeyLabel(unsigned keyCode);
// Builds out from a recorded key. key is the typed label for keys
// nsShortcutKeyLabel does not name: 1...8 bytes, no spaces or control
// characters. false, out untouched, when the shortcut or label is not allowed.
bool nsShortcutMake(unsigned keyCode, unsigned modifiers, const char *key, NSShortcut *out);
// The name nsShortcutMake would show (⌃⌥⇧⌘ and the label), allowed or not,
// so a refusal can say what was pressed. false when the label is not one.
bool nsShortcutName(unsigned keyCode, unsigned modifiers, const char *key, char *buf,
                    size_t size);
// The saved shortcuts file: one "lower" or "raise" line each,
// "<word> <keyCode> <modifiers> <label>". A missing, broken or not allowed
// line keeps that id's default; the same shortcut on both lines keeps both
// defaults. Returns a bit per id (1 << (id - 1)) read from text.
unsigned nsShortcutsParse(const char *text, NSShortcut out[2]);
// Why the recorder refused a key, for the note under the shortcut.
typedef enum {
  kNSRefusalOtherApps = 0,  // lone ⌘: "Other apps use ⌘K."
  kNSRefusalModifiers,      // too few modifiers: "Add two of ⌃ ⌥ ⌘."
  kNSRefusalSystem,         // a macOS shortcut: "Your Mac uses ⌃⌘Q."
  kNSRefusalApp,            // another app's hotkey: "Another app has ⌥⌘K."
  kNSRefusalOtherKey,       // the other warmth key has it
  kNSRefusalKey,            // no usable label, or registering failed
  kNSRefusalSave,           // the shortcuts file was not written
} NSShortcutRefusal;
// The note for why, NUL-terminated and cut to fit. pressed is the pressed
// shortcut's name. The first four end in "Try <suggestion>." when suggestion
// is a name, else "Pick a new one." Returns the full length, like snprintf.
int nsShortcutRefusal(NSShortcutRefusal why, const char *pressed, const char *suggestion,
                      char *buf, size_t size);
// The file text for shortcuts, NUL-terminated and cut to fit. Returns the
// full length, like snprintf.
int nsShortcutsFormat(const NSShortcut shortcuts[2], char *buf, size_t size);
bool nsShortcutSame(const NSShortcut *a, const NSShortcut *b);

// MARK: Daemon socket commands

// The first word of one socket line. A line is unknown unless every byte
// is a letter, a digit, a space, a tab, or a sign. That drops a second
// command, a quote, or a newline before any handler runs. Anything else,
// including the removed "brightness", "ddc" and "keys", is
// kNSCommandUnknown and is answered "failed". status is exact. max and
// ramp need a value. schedule, clock, login, dark and tone are the word
// alone or the word, a space, and a value. A line that starts with a
// number (after spaces, an optional sign) is a warmth; its value is
// checked later.
typedef enum {
  kNSCommandUnknown = 0,
  kNSCommandStatus,
  kNSCommandMax,
  kNSCommandRamp,
  kNSCommandSchedule,
  kNSCommandClock,
  kNSCommandLogin,
  kNSCommandDark,
  kNSCommandTone,
  kNSCommandWarmth,
} NSDaemonCommand;
NSDaemonCommand nsDaemonCommand(const char *line);

// MARK: License server and purchase pages

// Why a URL was refused. The checks run in this order and the first that
// fails is reported, so each rule can be tested on its own.
typedef enum {
  kNSLinkOK = 0,
  kNSLinkEmpty,        // NULL or no bytes
  kNSLinkControl,      // a NUL or other control character (0x00-0x1f, 0x7f)
  kNSLinkNotASCII,     // a space or a byte above 0x7f
  kNSLinkBackslash,    // "\" anywhere
  kNSLinkNoScheme,     // no "scheme://"
  kNSLinkUserinfo,     // "@" in the authority
  kNSLinkBadPort,      // a port that isn't 1-65535 in digits
  kNSLinkPortLeadingZero,  // a port written with a leading 0 ("08443")
  kNSLinkBadHost,      // empty host, leading or doubled dot, other characters
  kNSLinkTrailingDot,  // host ending in "."
  kNSLinkPath,         // origin only: a path, query or fragment
  kNSLinkUppercase,    // origin only: a capital letter in the scheme or host
  kNSLinkPort,         // purchase page only: any port
  kNSLinkScheme,       // not https (or loopback http where allowed)
  kNSLinkHost,         // purchase page only: not a Stripe page host
} NSLinkVerdict;

// The length is explicit: every byte of the string is checked, so an
// embedded NUL is refused instead of ending the string early.
//
// origin is a license server origin the app may talk to: "https://host" or
// "https://host:port", optionally ending in one "/", in lowercase, with no
// userinfo, path, query or fragment, and no leading 0 in the port. With allowLoopbackHTTP (test-key builds only),
// "http://127.0.0.1[:port]" and "http://localhost[:port]" too.
NSLinkVerdict nsLicenseOriginVerdict(const char *origin, size_t length, bool allowLoopbackHTTP);
bool nsLicenseOriginAllowed(const char *origin, size_t length, bool allowLoopbackHTTP);
// Why verdict refused a URL, as a phrase: "its port starts with 0". Used by
// make package and make install, so they report the app's own rule.
const char *nsLinkVerdictText(NSLinkVerdict verdict);
// url may be opened as Stripe Checkout or the billing portal: https, host
// exactly checkout.stripe.com or billing.stripe.com (any case), no
// userinfo, no port, nothing that isn't printable ASCII.
NSLinkVerdict nsPurchaseURLVerdict(const char *url, size_t length);
bool nsPurchaseURLAllowed(const char *url, size_t length);
// Whether NSWorkspace may open url. Every call reads nsPurchaseURLVerdict
// and nsLicenseOriginVerdict. A purchase page may open. A license-server
// origin may not: the app talks to it and does not browse it. Settings and
// the project pages are exact strings.
bool nsWorkspaceOpenAllowed(const char *url, size_t length, bool allowLoopbackHTTP);

#endif
