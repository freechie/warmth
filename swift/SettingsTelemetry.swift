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
import CWarmth

extension SettingsController {
  func privacySection() -> NSView {
    telemetrySwitch.target = self
    telemetrySwitch.action = #selector(telemetryChanged(_:))
    let preview = push("Preview…", #selector(showTelemetryPreview(_:)), "Preview anonymous usage payload")
    return section(
      "Privacy",
      rows: [
        row(
          "Anonymous usage stats",
          caption: "Off by default. Sends app version, macOS version, and schedule type once a day. Never sends your install ID.",
          control: telemetrySwitch
        ),
        row(
          "What's sent",
          caption: "Inspect the exact JSON payload before enabling.",
          control: preview
        ),
      ],
      footer: "Used only to prioritize macOS and schedule features. Never tied to your Mac."
    )
  }

  func showTelemetrySetting() {
    telemetrySwitch.state = UserDefaults.standard.bool(forKey: WarmthConstants.telemetryOptInKey) ? .on : .off
  }

  @objc func telemetryChanged(_ sender: NSSwitch) {
    let enabled = sender.state == .on
    UserDefaults.standard.set(enabled, forKey: WarmthConstants.telemetryOptInKey)
    onTelemetryOptInChanged?(enabled)
  }

  @objc func showTelemetryPreview(_ sender: NSButton) {
    telemetryPopover?.close()
    let popover = NSPopover()
    popover.behavior = .transient
    popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let controller = NSViewController()
    let view = telemetryPreviewView()
    controller.view = view
    popover.contentSize = view.frame.size
    popover.contentViewController = controller
    telemetryPopover = popover
    popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxX)
  }

  private func currentPreviewPayload() -> TelemetryPayload {
    let rawVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    let snapshot = facade?.snapshot() ?? .unavailable
    let licenseState: TelemetryLicenseState =
      rampPaidLicensed() ? .paid : (rampTrialActive() ? .trial : .unlicensed)
    let cliInstalled: Bool
    switch CLIInstaller.live.status() {
    case .installed, .externalInstall:
      cliInstalled = true
    case .notInstalled, .bundledMissing:
      cliInstalled = false
    }
    let nightShiftOK = snapshot.warmth != .unavailable && snapshot.warmth != .unreadable
    return telemetryPayload(
      appVersion: rawVersion,
      osMajor: osMajor,
      schedule: snapshot.schedule,
      licenseState: licenseState,
      cliInstalled: cliInstalled,
      nightShiftOK: nightShiftOK
    ) ?? TelemetryPayload(
      appVersion: "1.0.0",
      osMajor: String(max(15, osMajor)),
      schedule: telemetryScheduleName(snapshot.schedule),
      licenseState: licenseState.rawValue,
      cliInstalled: cliInstalled,
      nightShiftOK: nightShiftOK
    )
  }

  private func telemetryPreviewView() -> NSView {
    let width: CGFloat = 300
    let innerWidth = width - 28

    let title = NSTextField(labelWithString: "Exact JSON Payload")
    title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    title.textColor = .labelColor

    let code = NSTextField(wrappingLabelWithString: formatTelemetryPreview(currentPreviewPayload()))
    code.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    code.textColor = .labelColor
    code.isSelectable = true
    code.preferredMaxLayoutWidth = innerWidth - 16
    code.translatesAutoresizingMaskIntoConstraints = false

    let codeBox = SettingsGroupView()
    codeBox.wantsLayer = true
    codeBox.translatesAutoresizingMaskIntoConstraints = false
    codeBox.addSubview(code)
    NSLayoutConstraint.activate([
      code.leadingAnchor.constraint(equalTo: codeBox.leadingAnchor, constant: 10),
      code.trailingAnchor.constraint(equalTo: codeBox.trailingAnchor, constant: -10),
      code.topAnchor.constraint(equalTo: codeBox.topAnchor, constant: 8),
      code.bottomAnchor.constraint(equalTo: codeBox.bottomAnchor, constant: -8),
      codeBox.widthAnchor.constraint(equalToConstant: innerWidth),
    ])

    let note = NSTextField(
      wrappingLabelWithString: "Sent at most once every 24 hours only when enabled. No install ID, no secret, and no IP address is stored."
    )
    note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    note.textColor = .secondaryLabelColor
    note.preferredMaxLayoutWidth = innerWidth

    let stack = NSStackView(views: [title, codeBox, note])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
    stack.frame = NSRect(x: 0, y: 0, width: width, height: 220)
    stack.layoutSubtreeIfNeeded()
    let height = max(ceil(stack.fittingSize.height), 140)
    stack.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return stack
  }
}
