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
import os

// The update check does not follow a redirect, so a release reply cannot
// come from another host.
private final class UpdateFetch: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    _ = (session, task, response, request)
    return nil
  }
}

extension SettingsController {
  func updateFooter() -> NSView {
    let content = updateControls()
    let rule = MenuHairline(frame: .zero)
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    rule.heightAnchor.constraint(equalToConstant: 1 / max(scale, 1)).isActive = true
    let footer = NSView()
    content.translatesAutoresizingMaskIntoConstraints = false
    footer.addSubview(rule)
    footer.addSubview(content)
    NSLayoutConstraint.activate([
      rule.topAnchor.constraint(equalTo: footer.topAnchor),
      rule.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
      rule.widthAnchor.constraint(equalToConstant: cardWidth),
      content.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 14),
      content.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
      content.widthAnchor.constraint(equalToConstant: cardWidth - 20),
      content.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -20),
    ])
    return footer
  }

  private func updateControls() -> NSView {
    updateAuto.target = self
    updateAuto.action = #selector(updateAutoChanged(_:))
    let install = NSButton(checkboxWithTitle: "Install Updates Automatically", target: nil, action: nil)
    install.state = .off
    install.isEnabled = false
    install.toolTip = "Not available."
    let channelLabel = NSTextField(labelWithString: "Update to:")
    let channel = NSPopUpButton()
    channel.addItem(withTitle: "Stable versions")
    channel.setAccessibilityLabel("Update channel")
    let info = NSButton()
    info.bezelStyle = .helpButton
    info.title = ""
    info.target = self
    info.action = #selector(showVariantInfo(_:))
    info.toolTip = "Version and variant"
    info.setAccessibilityLabel("Version and variant")
    let channelRow = NSStackView(views: [channelLabel, channel, info])
    channelRow.orientation = .horizontal
    channelRow.alignment = .centerY
    channelRow.spacing = 6
    updateLast.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    updateLast.textColor = .secondaryLabelColor
    updateLast.alignment = .right
    updateStatus.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    updateStatus.textColor = .secondaryLabelColor
    updateStatus.alignment = .right
    let download = aboutLink("Download…", "https://github.com/freechie/warmth/releases/latest")
    download.isHidden = true
    updateDownload = download
    let statusRow = NSStackView(views: [updateStatus, download])
    statusRow.orientation = .horizontal
    statusRow.alignment = .firstBaseline
    statusRow.spacing = 8
    statusRow.detachesHiddenViews = true
    let check = push("Check Now", #selector(checkForUpdatesNow(_:)), "Check Now")
    updateCheckButton = check
    let column = NSStackView(views: [
      updatePair(updateAuto, check),
      updatePair(install, updateLast, baseline: install),
      updatePair(channelRow, statusRow, baseline: channelLabel),
    ])
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 8
    for row in column.arrangedSubviews {
      row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }
    showSavedUpdate()
    return column
  }

  private func updatePair(_ left: NSView, _ right: NSView, baseline: NSView? = nil) -> NSView {
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    right.setContentHuggingPriority(.required, for: .horizontal)
    let row = NSStackView(views: [left, spacer, right])
    row.orientation = .horizontal
    row.alignment = baseline == nil ? .centerY : .firstBaseline
    row.spacing = 12
    if let baseline {
      right.firstBaselineAnchor.constraint(equalTo: baseline.firstBaselineAnchor).isActive = true
    }
    return row
  }

  @objc private func updateAutoChanged(_ sender: NSButton) {
    UserDefaults.standard.set(sender.state == .on, forKey: Self.updateAutoKey)
    if sender.state == .on {
      checkForUpdates(manual: false)
    }
  }

  @objc private func checkForUpdatesNow(_ sender: NSButton) {
    checkForUpdates(manual: true)
  }

  func checkForUpdates(manual: Bool) {
    if updateChecking { return }
    if !manual && !updateIsStale() { return }
    updateChecking = true
    updateCheckButton?.isEnabled = false
    applyUpdateLine(updateLineWhileFetching(manual: manual, standing: updateStanding))
    let local = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    Task { [weak self] in
      let notice = await Self.fetchUpdateNotice(local: local)
      guard let self else { return }
      self.updateChecking = false
      self.updateCheckButton?.isEnabled = true
      guard let notice else {
        self.applyUpdateLine(updateLineAfterFetch(manual: manual, standing: self.updateStanding, notice: nil))
        return
      }
      let now = Date()
      UserDefaults.standard.set(now, forKey: Self.updateCheckedKey)
      UserDefaults.standard.set(notice, forKey: Self.updateMessageKey)
      self.updateLast.stringValue = "Last check: \(self.updateDate(now))"
      self.updateStanding = .notice(notice)
      self.applyUpdateLine(self.updateStanding)
    }
  }

  private func applyUpdateLine(_ line: UpdateLine) {
    let text = updateLineText(line)
    updateStatus.stringValue = text
    updateDownload?.isHidden = !isUpdateAvailableNotice(text)
  }

  private func showSavedUpdate() {
    updateAuto.state = updateAutoOn() ? .on : .off
    if let stamp = UserDefaults.standard.object(forKey: Self.updateCheckedKey) as? Date {
      updateLast.stringValue = "Last check: \(updateDate(stamp))"
    } else {
      updateLast.stringValue = "Last check: Never"
    }
    let local = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    if let saved = UserDefaults.standard.string(forKey: Self.updateMessageKey),
      let resolved = resolvedSavedUpdateNotice(saved, localVersion: local)
    {
      if resolved != saved {
        UserDefaults.standard.set(resolved, forKey: Self.updateMessageKey)
      }
      updateStanding = .notice(resolved)
    } else {
      if UserDefaults.standard.object(forKey: Self.updateMessageKey) != nil {
        UserDefaults.standard.removeObject(forKey: Self.updateMessageKey)
      }
      updateStanding = .notCheckedYet
    }
    applyUpdateLine(updateStanding)
  }

  private func updateAutoOn() -> Bool {
    if UserDefaults.standard.object(forKey: Self.updateAutoKey) == nil { return true }
    return UserDefaults.standard.bool(forKey: Self.updateAutoKey)
  }

  private func updateIsStale() -> Bool {
    guard updateAutoOn() else { return false }
    guard let stamp = UserDefaults.standard.object(forKey: Self.updateCheckedKey) as? Date else { return true }
    return Date().timeIntervalSince(stamp) > 60 * 60 * 24
  }

  private static let updateDateFormatter: DateFormatter = {
    let format = DateFormatter()
    format.dateStyle = .short
    format.timeStyle = .short
    return format
  }()

  private func updateDate(_ date: Date) -> String {
    Self.updateDateFormatter.string(from: date)
  }

  private static let updateAutoKey = "warmth.update.auto"
  private static let updateCheckedKey = "warmth.update.checkedAt"
  private static let updateMessageKey = "warmth.update.message"

  nonisolated private static let maxUpdateResponseBytes = 262_144

  nonisolated private static func fetchUpdateNotice(local: String) async -> String? {
    guard let url = URL(string: "https://api.github.com/repos/freechie/warmth/releases/latest") else { return nil }
    var request = URLRequest(url: url)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("Warmth/\(local.isEmpty ? "dev" : local)", forHTTPHeaderField: "User-Agent")
    request.timeoutInterval = 20
    let session = URLSession(configuration: .ephemeral, delegate: UpdateFetch(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    do {
      let (bytes, response) = try await session.bytes(for: request)
      guard let http = response as? HTTPURLResponse, http.url?.host == "api.github.com" else { return nil }
      if http.statusCode == 404 { return WarmthConstants.noReleasePublishedNotice }
      guard http.statusCode == 200 else { return nil }
      if http.expectedContentLength > Int64(maxUpdateResponseBytes) {
        session.invalidateAndCancel()
        return nil
      }
      var data = Data()
      data.reserveCapacity(8192)
      for try await byte in bytes {
        guard data.count < maxUpdateResponseBytes else {
          session.invalidateAndCancel()
          return nil
        }
        data.append(byte)
      }
      struct Release: Decodable {
        let tagName: String
        enum CodingKeys: String, CodingKey {
          case tagName = "tag_name"
        }
      }
      let tag = try JSONDecoder().decode(Release.self, from: data).tagName
      let notice = updateNotice(local: local, remoteTag: tag)
      guard notice != WarmthConstants.updateCheckFailedNotice else { return nil }
      return notice
    } catch {
      settingsLog.error("update check failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func appVersionText() -> String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String
    let build = info?["CFBundleVersion"] as? String
    if let version, let build {
      return "Version \(version) (\(build))"
    }
    if let version {
      return "Version \(version)"
    }
    return "Development build"
  }

  @objc private func showVariantInfo(_ sender: NSButton) {
    let popover = variantPopover ?? NSPopover()
    if variantPopover == nil {
      popover.behavior = .transient
      popover.contentSize = NSSize(width: 280, height: 120)
      let controller = NSViewController()
      let view = variantInfoView()
      controller.view = view
      popover.contentSize = view.frame.size
      popover.contentViewController = controller
      variantPopover = popover
    }
    popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxX)
  }

  private func variantInfoView() -> NSView {
    let version = NSTextField(labelWithString: appVersionText())
    version.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    version.isSelectable = true
    let kind = NSTextField(labelWithString: "Standalone variant")
    kind.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    kind.textColor = .secondaryLabelColor
    let message = "This is the standalone Warmth build. Open source builds are not available yet."
    let text = NSTextField(wrappingLabelWithString: message)
    text.font = .systemFont(ofSize: NSFont.systemFontSize)
    text.preferredMaxLayoutWidth = 252
    let stack = NSStackView(views: [version, kind, text])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 4
    stack.setCustomSpacing(8, after: kind)
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
    let width: CGFloat = 280
    stack.frame = NSRect(x: 0, y: 0, width: width, height: 160)
    stack.layoutSubtreeIfNeeded()
    let height = max(stack.fittingSize.height, 96)
    stack.frame = NSRect(x: 0, y: 0, width: width, height: height)
    return stack
  }
}
