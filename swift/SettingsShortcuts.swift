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

import AppKit
import Carbon
import CWarmth

extension SettingsController {
  func keyboardSection() -> NSView {
    let titles = ["Lower Warmth", "Raise Warmth"]
    let captions = [
      "Hold to step down.",
      "Hold to step up.",
    ]
    var rows: [NSView] = []
    for index in 0..<2 {
      let button = push("", #selector(recordShortcut(_:)), titles[index])
      button.tag = index
      shortcutButtons.append(button)
      let note = NSTextField(labelWithString: "")
      note.textColor = .secondaryLabelColor
      note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
      shortcutNotes.append(note)
      let dot = SettingsDot(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
      dot.translatesAutoresizingMaskIntoConstraints = false
      dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
      dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
      shortcutDots.append(dot)
      let state = NSStackView(views: [dot, note])
      state.orientation = .horizontal
      state.alignment = .centerY
      state.spacing = 6
      let control = NSStackView(views: [state, button])
      control.orientation = .horizontal
      control.spacing = 10
      rows.append(row(titles[index], caption: captions[index], control: control))
    }
    let reset = push("Restore Defaults", #selector(restoreShortcuts(_:)), "Restore Defaults")
    rows.append(row("Defaults", caption: "⌃⌥⌘− and ⌃⌥⌘=.", control: reset))
    return section("Keyboard", rows: rows, footer: "Click, then press the keys. Esc cancels.")
  }

  func showShortcuts() {
    let pair = WarmthHotKeys.shared.shortcutPair()
    let shortcuts = [pair.0, pair.1]
    let ready = WarmthHotKeys.shared.keyStatuses()
    for index in 0..<shortcutButtons.count {
      let recording = recordingIndex == index
      shortcutButtons[index].title = recording ? "Type Shortcut…" : shortcutLabel(shortcuts[index])
      if recording, let recordNote {
        shortcutNotes[index].stringValue = recordNote
        shortcutDots[index].color = .controlAccentColor
      } else if recording {
        shortcutNotes[index].stringValue = "Recording"
        shortcutDots[index].color = .controlAccentColor
      } else if index < ready.count {
        shortcutNotes[index].stringValue = ready[index].ready ? "On" : "Not registered"
        shortcutDots[index].color = ready[index].ready ? .systemGreen : .systemOrange
      }
    }
  }

  @objc private func recordShortcut(_ sender: NSButton) {
    let index = sender.tag
    if recordingIndex == index {
      stopRecording(resume: true)
      return
    }
    stopRecording(resume: true)
    recordingIndex = index
    recordNote = nil
    WarmthHotKeys.shared.pauseForRecording()
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
      if event.type == .leftMouseDown || event.type == .rightMouseDown {
        let clickWindow = event.window
        let location = event.locationInWindow
        MainActor.assumeIsolated {
          guard let self, self.recordingIndex != nil else { return }
          let onShortcutButton = clickWindow === self.window && self.shortcutButtons.contains { button in
            button.bounds.contains(button.convert(location, from: nil))
          }
          if !onShortcutButton {
            self.stopRecording(resume: true)
          }
        }
        return event
      }
      let isRepeat = event.isARepeat
      let keyCode = event.keyCode
      let flags = event.modifierFlags
      let key = event.characters(byApplyingModifiers: [])
      let consumed = MainActor.assumeIsolated {
        self?.record(isRepeat: isRepeat, keyCode: keyCode, flags: flags, key: key) ?? false
      }
      return consumed ? nil : event
    }
    showShortcuts()
  }

  @objc private func restoreShortcuts(_ sender: NSButton) {
    stopRecording(resume: false)
    _ = WarmthHotKeys.shared.restoreDefaultShortcuts()
    showShortcuts()
  }

  private func record(isRepeat: Bool, keyCode rawCode: UInt16, flags rawFlags: NSEvent.ModifierFlags, key typed: String?) -> Bool {
    if isRepeat { return true }
    let flags = rawFlags.intersection(.deviceIndependentFlagsMask)
    var modifiers: UInt32 = 0
    if flags.contains(.command) { modifiers |= UInt32(kNSHotKeyCommand) }
    if flags.contains(.shift) { modifiers |= UInt32(kNSHotKeyShift) }
    if flags.contains(.option) { modifiers |= UInt32(kNSHotKeyOption) }
    if flags.contains(.control) { modifiers |= UInt32(kNSHotKeyControl) }
    if rawCode == UInt16(kVK_Escape), modifiers == 0 {
      stopRecording(resume: true)
      return true
    }
    if modifiers == UInt32(kNSHotKeyCommand),
      rawCode == UInt16(kVK_ANSI_W) || rawCode == UInt16(kVK_ANSI_Q)
    {
      stopRecording(resume: true)
      return false
    }
    let key = typed?.uppercased() ?? ""
    let keyCode = UInt32(rawCode)
    guard let index = recordingIndex else { return true }
    let statuses = WarmthHotKeys.shared.shortcutPair()
    let other = index == 0 ? statuses.1 : statuses.0
    if !nsShortcutAllowed(keyCode, modifiers) {
      var pressed = [CChar](repeating: 0, count: 40)
      let named = key.withCString { nsShortcutName(keyCode, modifiers, $0, &pressed, pressed.count) }
      let loneCommand = modifiers == UInt32(kNSHotKeyCommand)
      noteRefusal(loneCommand && named ? kNSRefusalOtherApps : kNSRefusalModifiers, pressed: named ? pressed : nil)
      return true
    }
    var shortcut = NSShortcut()
    let made = key.withCString { nsShortcutMake(keyCode, modifiers, $0, &shortcut) }
    guard made else {
      noteRefusal(kNSRefusalKey, pressed: nil)
      return true
    }
    var otherShortcut = other
    if nsShortcutSame(&shortcut, &otherShortcut) {
      noteRefusal(kNSRefusalOtherKey, name: shortcutLabel(shortcut))
      return true
    }
    if WarmthHotKeys.shared.systemShortcutTaken(shortcut) {
      noteRefusal(kNSRefusalSystem, name: shortcutLabel(shortcut))
      return true
    }
    let saved: Bool
    if index == 0 {
      saved = WarmthHotKeys.shared.saveShortcuts(lower: shortcut, raise: statuses.1)
    } else {
      saved = WarmthHotKeys.shared.saveShortcuts(lower: statuses.0, raise: shortcut)
    }
    if saved {
      stopRecording(resume: false)
    } else {
      noteRefusal(kNSRefusalSave, name: shortcutLabel(shortcut))
    }
    return true
  }

  private func noteRefusal(_ why: NSShortcutRefusal, pressed: UnsafePointer<CChar>?) {
    var note = [CChar](repeating: 0, count: 160)
    _ = nsShortcutRefusal(why, pressed, nil, &note, note.count)
    recordNote = note.withUnsafeBufferPointer { buffer in
      guard let base = buffer.baseAddress else { return "" }
      return String(cString: base)
    }
    showShortcuts()
  }

  private func noteRefusal(_ why: NSShortcutRefusal, name: String) {
    name.withCString { noteRefusal(why, pressed: $0) }
  }

  func stopRecording(resume: Bool) {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }
    let was = recordingIndex != nil
    recordingIndex = nil
    recordNote = nil
    if was, resume {
      WarmthHotKeys.shared.resumeAfterRecording()
    }
    showShortcuts()
  }
}
