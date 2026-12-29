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

extension SettingsController {
  func cliSection() -> NSView {
    cliInstallButton.title = "Install"
    cliInstallButton.bezelStyle = .rounded
    cliInstallButton.target = self
    cliInstallButton.action = #selector(installCLI(_:))
    cliInstallButton.setAccessibilityLabel("Install warmth CLI")
    cliInstallButton.setContentHuggingPriority(.required, for: .horizontal)
    cliInstallButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let installRow = cliInstallRow()
    var rows: [NSView] = [installRow]
    for item in CLIInstaller.quickCommands {
      rows.append(cliCommandRow(item))
    }
    showCLIStatus()
    return section("Command Line", rows: rows, footer: "Control Warmth from Terminal or scripts.")
  }

  private func cliInstallRow() -> NSView {
    let title = NSTextField(labelWithString: "warmth CLI")
    title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    title.textColor = .labelColor

    cliStatusCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    cliStatusCaption.textColor = .secondaryLabelColor
    cliStatusCaption.preferredMaxLayoutWidth = cardWidth - 28 - 96 - 16
    cliStatusCaption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cliStatusCaption.setContentCompressionResistancePriority(.required, for: .vertical)

    let words = NSStackView(views: [title, cliStatusCaption])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    cliStatusCaption.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true

    let head = NSStackView(views: [words, cliInstallButton])
    head.orientation = .horizontal
    head.alignment = .centerY
    head.spacing = 16
    head.distribution = .fill
    head.setHuggingPriority(.defaultLow, for: .horizontal)

    let snippet = NSTextField(labelWithString: CLIInstaller.localBinPathSnippet)
    snippet.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    snippet.textColor = .secondaryLabelColor
    snippet.isSelectable = true
    snippet.lineBreakMode = .byTruncatingMiddle
    snippet.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let copyPath = cliCopyButton(for: CLIInstaller.localBinPathSnippet, label: "Copy PATH export command")
    let hintLine = NSStackView(views: [snippet, copyPath])
    hintLine.orientation = .horizontal
    hintLine.alignment = .centerY
    hintLine.spacing = 10
    hintLine.distribution = .fill
    hintLine.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
    hintLine.translatesAutoresizingMaskIntoConstraints = false

    let hintBox = SettingsGroupView()
    hintBox.wantsLayer = true
    hintBox.translatesAutoresizingMaskIntoConstraints = false
    hintBox.addSubview(hintLine)
    NSLayoutConstraint.activate([
      hintLine.leadingAnchor.constraint(equalTo: hintBox.leadingAnchor),
      hintLine.trailingAnchor.constraint(equalTo: hintBox.trailingAnchor),
      hintLine.topAnchor.constraint(equalTo: hintBox.topAnchor),
      hintLine.bottomAnchor.constraint(equalTo: hintBox.bottomAnchor),
    ])
    hintBox.isHidden = true
    cliPathHintBox = hintBox

    let content = NSStackView(views: [head, hintBox])
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 8
    content.detachesHiddenViews = true
    content.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    content.translatesAutoresizingMaskIntoConstraints = false

    let innerWidth = cardWidth - 28
    head.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
    hintBox.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      content.topAnchor.constraint(equalTo: row.topAnchor),
      content.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: cardWidth),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    return row
  }

  private func cliCommandRow(_ item: CLIQuickCommand) -> NSView {
    let command = NSTextField(labelWithString: item.command)
    command.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    command.textColor = .labelColor
    command.lineBreakMode = .byTruncatingTail

    let summary = SettingsFormCaption(wrappingLabelWithString: item.summary)
    summary.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    summary.textColor = .secondaryLabelColor
    summary.preferredMaxLayoutWidth = cardWidth - 28 - 64 - 12
    summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    summary.setContentCompressionResistancePriority(.required, for: .vertical)

    let words = NSStackView(views: [command, summary])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 3
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    summary.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true

    let copy = cliCopyButton(for: item.command, label: "Copy \(item.command)")
    let line = NSStackView(views: [words, copy])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = 12
    line.distribution = .fill
    line.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    line.translatesAutoresizingMaskIntoConstraints = false

    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      line.topAnchor.constraint(equalTo: row.topAnchor),
      line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: cardWidth),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    return row
  }

  private func cliCopyButton(for text: String, label: String) -> NSButton {
    let button = NSButton(title: "Copy", target: self, action: #selector(copyCLICommand(_:)))
    button.bezelStyle = .rounded
    button.controlSize = .small
    button.setAccessibilityLabel(label)
    button.setContentHuggingPriority(.required, for: .horizontal)
    button.setContentCompressionResistancePriority(.required, for: .horizontal)
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
    cliCommandButtons[ObjectIdentifier(button)] = text
    return button
  }

  func showCLIStatus() {
    let installer = CLIInstaller.live
    let status = installer.status()
    cliStatusCaption.textColor = .secondaryLabelColor
    switch status {
    case .bundledMissing:
      cliStatusCaption.stringValue = "Run Warmth.app to install the bundled CLI."
      cliInstallButton.title = "Install"
      cliInstallButton.isEnabled = false
      cliPathHintBox?.isHidden = true
    case .installed(let path, let inPath):
      let short = installer.abbreviatePath(path)
      cliStatusCaption.stringValue = inPath
        ? "Installed at \(short)."
        : "Installed at \(short). Add ~/.local/bin to your PATH to run warmth in Terminal."
      cliInstallButton.title = "Installed"
      cliInstallButton.isEnabled = false
      cliPathHintBox?.isHidden = inPath
    case .externalInstall(let path, let isSymlink, let inPath):
      let short = installer.abbreviatePath(path)
      if isSymlink {
        cliStatusCaption.stringValue = "Linked at \(short) (another target)."
        cliInstallButton.title = "Re-link"
        cliInstallButton.isEnabled = true
      } else {
        cliStatusCaption.stringValue = "Using existing CLI at \(short)."
        cliInstallButton.title = "Installed"
        cliInstallButton.isEnabled = false
      }
      cliPathHintBox?.isHidden = inPath || !short.hasPrefix("~/.local/bin/")
    case .notInstalled(let targetPath, _):
      let short = installer.abbreviatePath(targetPath)
      cliStatusCaption.stringValue = "Link the bundled warmth command to \(short)."
      cliInstallButton.title = "Install"
      cliInstallButton.isEnabled = true
      cliPathHintBox?.isHidden = true
    }
  }

  func resetCLICopyButtons() {
    for (_, work) in cliCopyResetWork {
      work.cancel()
    }
    cliCopyResetWork.removeAll()
  }

  @objc func installCLI(_ sender: NSButton) {
    switch CLIInstaller.live.install() {
    case .success:
      showCLIStatus()
      onCLIChanged?()
    case .failure(let error):
      showCLIStatus()
      cliStatusCaption.stringValue = error.message
      cliStatusCaption.textColor = .systemOrange
    }
  }

  @objc func copyCLICommand(_ sender: NSButton) {
    let id = ObjectIdentifier(sender)
    guard let text = cliCommandButtons[id] else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)

    cliCopyResetWork[id]?.cancel()
    sender.title = "Copied"
    let work = DispatchWorkItem { [weak self, weak sender] in
      sender?.title = "Copy"
      self?.cliCopyResetWork.removeValue(forKey: id)
    }
    cliCopyResetWork[id] = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
  }
}
