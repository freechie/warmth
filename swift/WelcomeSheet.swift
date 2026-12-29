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

private final class WelcomeWindow: NSWindow {
  override func cancelOperation(_ sender: Any?) {
    performClose(sender)
  }
}

@MainActor
final class WelcomeController: NSObject, NSWindowDelegate {
  private var window: NSWindow?
  private let cliStatusLabel = SettingsFormCaption(wrappingLabelWithString: "")
  private let cliInstallButton = NSButton(title: "Install CLI", target: nil, action: nil)
  private var cliPathHintBox: NSView?
  private var pathCopyButton: NSButton?
  private var pathCopyResetWork: DispatchWorkItem?
  private var openingSettings = false

  var onOpenSettings: (() -> Void)?
  var onGetStarted: (() -> Void)?
  var onCLIChanged: (() -> Void)?
  var isSettingsVisible: (() -> Bool)?

  private static let windowWidth: CGFloat = 460
  private static let cardWidth: CGFloat = 408

  func showIfFirstRun() {
    guard !UserDefaults.standard.bool(forKey: WarmthConstants.welcomeShownKey) else { return }
    guard ProcessInfo.processInfo.environment["WARMTH_SKIP_WELCOME"] == nil else { return }
    show()
  }

  func show() {
    if window == nil {
      window = makeWindow()
    }
    refreshCLIStatus()
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    window?.center()
    window?.makeKeyAndOrderFront(nil)
  }

  func refreshCLIStatus() {
    let installer = CLIInstaller.live
    let status = installer.status()
    cliStatusLabel.textColor = .secondaryLabelColor
    switch status {
    case .bundledMissing:
      cliStatusLabel.stringValue = "Run Warmth.app to install the bundled CLI."
      cliInstallButton.title = "Install CLI"
      cliInstallButton.isEnabled = false
      cliPathHintBox?.isHidden = true
    case .installed(let path, let inPath):
      let short = installer.abbreviatePath(path)
      cliStatusLabel.stringValue = inPath
        ? "Installed at \(short). Try warmth 40 in Terminal."
        : "Installed at \(short). Add ~/.local/bin to PATH to use warmth."
      cliInstallButton.title = "Installed"
      cliInstallButton.isEnabled = false
      cliPathHintBox?.isHidden = inPath
    case .externalInstall(let path, let isSymlink, let inPath):
      let short = installer.abbreviatePath(path)
      if isSymlink {
        cliStatusLabel.stringValue = "Linked at \(short) (another target)."
        cliInstallButton.title = "Re-link"
        cliInstallButton.isEnabled = true
      } else {
        cliStatusLabel.stringValue = "Using existing CLI at \(short)."
        cliInstallButton.title = "Installed"
        cliInstallButton.isEnabled = false
      }
      cliPathHintBox?.isHidden = inPath || !short.hasPrefix("~/.local/bin/")
    case .notInstalled(let targetPath, _):
      let short = installer.abbreviatePath(targetPath)
      cliStatusLabel.stringValue = "Install warmth to \(short) for Terminal and scripts."
      cliInstallButton.title = "Install CLI"
      cliInstallButton.isEnabled = true
      cliPathHintBox?.isHidden = true
    }
    resizeWindowToFit()
  }

  private func resizeWindowToFit() {
    guard let window, let content = window.contentViewController?.view else { return }
    content.layoutSubtreeIfNeeded()
    let fitting = content.fittingSize
    guard fitting.height > 1 else { return }
    window.setContentSize(NSSize(width: Self.windowWidth, height: ceil(fitting.height)))
  }

  func windowWillClose(_ notification: Notification) {
    pathCopyResetWork?.cancel()
    pathCopyResetWork = nil
    pathCopyButton?.title = "Copy"
    markShown()
    if !openingSettings, isSettingsVisible?() != true {
      NSApp.setActivationPolicy(.accessory)
    }
  }

  private func markShown() {
    UserDefaults.standard.set(true, forKey: WarmthConstants.welcomeShownKey)
  }

  private func makeWindow() -> NSWindow {
    let content = buildContent()
    let controller = NSViewController()
    controller.view = content

    let window = WelcomeWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 420),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.contentViewController = controller
    window.identifier = NSUserInterfaceItemIdentifier("WarmthWelcome")
    window.title = "Welcome to Warmth"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.canHide = false
    window.delegate = self
    content.layoutSubtreeIfNeeded()
    let fitting = content.fittingSize
    if fitting.height > 1 {
      window.setContentSize(NSSize(width: Self.windowWidth, height: ceil(fitting.height)))
    }
    window.center()
    return window
  }

  private func buildContent() -> NSView {
    let icon = NSImageView(image: warmthAppTileImage(size: 64))
    icon.imageScaling = .scaleNone
    icon.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 64),
      icon.heightAnchor.constraint(equalToConstant: 64),
    ])

    let title = NSTextField(labelWithString: "Welcome to Warmth")
    title.font = .systemFont(ofSize: 20, weight: .semibold)
    title.textColor = .labelColor
    title.alignment = .center

    let subtitle = SettingsFormCaption(
      wrappingLabelWithString: "Warmth lives in your menu bar — click the sun icon anytime."
    )
    subtitle.font = .systemFont(ofSize: NSFont.systemFontSize)
    subtitle.textColor = .secondaryLabelColor
    subtitle.alignment = .center
    subtitle.preferredMaxLayoutWidth = Self.cardWidth - 24

    let header = NSStackView(views: [icon, title, subtitle])
    header.orientation = .vertical
    header.alignment = .centerX
    header.spacing = 6
    header.setCustomSpacing(10, after: icon)

    let card = buildFeatureCard()

    let openSettings = NSButton(title: "Open Settings…", target: self, action: #selector(openSettingsClicked(_:)))
    openSettings.bezelStyle = .rounded

    let getStarted = NSButton(title: "Get Started", target: self, action: #selector(getStartedClicked(_:)))
    getStarted.bezelStyle = .rounded
    getStarted.bezelColor = .controlAccentColor
    getStarted.keyEquivalent = "\r"

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let footer = NSStackView(views: [openSettings, spacer, getStarted])
    footer.orientation = .horizontal
    footer.alignment = .centerY
    footer.spacing = 12
    footer.widthAnchor.constraint(equalToConstant: Self.cardWidth).isActive = true

    let stack = NSStackView(views: [header, card, footer])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 20
    stack.edgeInsets = NSEdgeInsets(top: 36, left: 26, bottom: 24, right: 26)
    stack.translatesAutoresizingMaskIntoConstraints = false

    let root = NSView()
    root.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      stack.topAnchor.constraint(equalTo: root.topAnchor),
      stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      root.widthAnchor.constraint(equalToConstant: Self.windowWidth),
    ])
    return root
  }

  private func buildFeatureCard() -> NSView {
    let rows: [NSView] = [
      featureRow(
        symbol: "sun.horizon.fill",
        title: "Menu Bar Slider",
        body: "Drag to warm your display live, or set a custom evening ramp in Warmth Pro."
      ),
      cliFeatureRow(),
      featureRow(
        symbol: "keyboard",
        title: "Shortcuts & Settings",
        body: "Set global hotkeys, bar colors, and Launch at Login in Settings."
      ),
    ]

    var parts: [NSView] = []
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for row in rows {
      if !parts.isEmpty {
        let sep = SettingsRowSeparator(frame: .zero)
        sep.wantsLayer = true
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: Self.cardWidth - 36).isActive = true
        sep.heightAnchor.constraint(equalToConstant: 1 / max(scale, 1)).isActive = true
        parts.append(sep)
      }
      parts.append(row)
    }

    let stack = NSStackView(views: parts)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 0
    stack.translatesAutoresizingMaskIntoConstraints = false

    let box = SettingsGroupView()
    box.wantsLayer = true
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      stack.topAnchor.constraint(equalTo: box.topAnchor),
      stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      box.widthAnchor.constraint(equalToConstant: Self.cardWidth),
    ])
    return box
  }

  private func featureIcon(_ symbolName: String) -> NSView {
    let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
      .withSymbolConfiguration(config)
    let view = NSImageView()
    view.image = image
    view.contentTintColor = .controlAccentColor
    view.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      view.widthAnchor.constraint(equalToConstant: 24),
      view.heightAnchor.constraint(equalToConstant: 24),
    ])
    view.setContentHuggingPriority(.required, for: .horizontal)
    view.setContentCompressionResistancePriority(.required, for: .horizontal)
    return view
  }

  private func featureRow(symbol: String, title: String, body: String) -> NSView {
    let icon = featureIcon(symbol)

    let heading = NSTextField(labelWithString: title)
    heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    heading.textColor = .labelColor

    let caption = SettingsFormCaption(wrappingLabelWithString: body)
    caption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    caption.textColor = .secondaryLabelColor
    caption.preferredMaxLayoutWidth = Self.cardWidth - 36 - 24 - 14
    caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    caption.setContentCompressionResistancePriority(.required, for: .vertical)

    let words = NSStackView(views: [heading, caption])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 4
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    caption.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true

    let line = NSStackView(views: [icon, words])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = 14
    line.distribution = .fill
    line.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
    line.translatesAutoresizingMaskIntoConstraints = false

    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      line.topAnchor.constraint(equalTo: row.topAnchor),
      line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: Self.cardWidth),
    ])
    return row
  }

  private func cliFeatureRow() -> NSView {
    let icon = featureIcon("terminal")

    let heading = NSTextField(labelWithString: "Command Line (warmth)")
    heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    heading.textColor = .labelColor

    let innerWidth = Self.cardWidth - 36

    cliStatusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    cliStatusLabel.textColor = .secondaryLabelColor
    cliStatusLabel.preferredMaxLayoutWidth = innerWidth - 24 - 14 - 84 - 14
    cliStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    cliStatusLabel.setContentCompressionResistancePriority(.required, for: .vertical)

    let words = NSStackView(views: [heading, cliStatusLabel])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 4
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    cliStatusLabel.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true

    cliInstallButton.title = "Install CLI"
    cliInstallButton.bezelStyle = .rounded
    cliInstallButton.controlSize = .small
    cliInstallButton.target = self
    cliInstallButton.action = #selector(installCLIClicked(_:))
    cliInstallButton.setContentHuggingPriority(.required, for: .horizontal)
    cliInstallButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let topLine = NSStackView(views: [icon, words, cliInstallButton])
    topLine.orientation = .horizontal
    topLine.alignment = .centerY
    topLine.spacing = 14
    topLine.distribution = .fill

    let snippet = NSTextField(labelWithString: CLIInstaller.localBinPathSnippet)
    snippet.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    snippet.textColor = .secondaryLabelColor
    snippet.isSelectable = true
    snippet.lineBreakMode = .byTruncatingMiddle
    snippet.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let copy = NSButton(title: "Copy", target: self, action: #selector(copyPathSnippet(_:)))
    copy.bezelStyle = .rounded
    copy.controlSize = .small
    copy.setAccessibilityLabel("Copy PATH export command")
    copy.setContentHuggingPriority(.required, for: .horizontal)
    copy.setContentCompressionResistancePriority(.required, for: .horizontal)
    copy.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
    pathCopyButton = copy

    let hintLine = NSStackView(views: [snippet, copy])
    hintLine.orientation = .horizontal
    hintLine.alignment = .centerY
    hintLine.spacing = 8
    hintLine.distribution = .fill
    hintLine.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 6)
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

    let content = NSStackView(views: [topLine, hintBox])
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 10
    content.detachesHiddenViews = true
    content.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
    content.translatesAutoresizingMaskIntoConstraints = false

    topLine.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
    hintBox.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      content.topAnchor.constraint(equalTo: row.topAnchor),
      content.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: Self.cardWidth),
    ])
    return row
  }

  @objc private func installCLIClicked(_ sender: NSButton) {
    switch CLIInstaller.live.install() {
    case .success:
      refreshCLIStatus()
      onCLIChanged?()
    case .failure(let error):
      refreshCLIStatus()
      cliStatusLabel.stringValue = error.message
      cliStatusLabel.textColor = .systemOrange
    }
  }

  @objc private func copyPathSnippet(_ sender: NSButton) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(CLIInstaller.localBinPathSnippet, forType: .string)

    pathCopyResetWork?.cancel()
    sender.title = "Copied"
    let work = DispatchWorkItem { [weak self] in
      self?.pathCopyButton?.title = "Copy"
      self?.pathCopyResetWork = nil
    }
    pathCopyResetWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
  }

  @objc private func getStartedClicked(_ sender: NSButton) {
    markShown()
    window?.close()
    onGetStarted?()
  }

  @objc private func openSettingsClicked(_ sender: NSButton) {
    openingSettings = true
    markShown()
    window?.close()
    openingSettings = false
    onOpenSettings?()
  }
}

@MainActor
final class MenuBarPointer: NSObject, NSPopoverDelegate {
  private var popover: NSPopover?
  private weak var anchorButton: NSStatusBarButton?

  func show(relativeTo button: NSStatusBarButton) {
    close()
    guard let anchorWindow = button.window else { return }

    let width: CGFloat = 252
    let content = buildContent(width: width)
    content.layoutSubtreeIfNeeded()
    let fitting = content.fittingSize

    let controller = NSViewController()
    controller.view = content

    let popover = NSPopover()
    popover.behavior = .transient
    popover.animates = true
    popover.delegate = self
    popover.contentViewController = controller
    popover.contentSize = NSSize(width: width, height: max(ceil(fitting.height), 96))
    self.popover = popover
    self.anchorButton = button

    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(anchorWindowChanged(_:)), name: NSWindow.didMoveNotification, object: anchorWindow)
    center.addObserver(self, selector: #selector(anchorWindowChanged(_:)), name: NSWindow.didResizeNotification, object: anchorWindow)

    NSApp.activate(ignoringOtherApps: true)
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }

  func close() {
    stopObserving()
    popover?.performClose(nil)
    popover = nil
  }

  func popoverDidClose(_ notification: Notification) {
    stopObserving()
    popover = nil
  }

  private func stopObserving() {
    NotificationCenter.default.removeObserver(self)
    anchorButton = nil
  }

  @objc private func anchorWindowChanged(_ notification: Notification) {
    guard let popover, popover.isShown, let button = anchorButton else { return }
    popover.positioningRect = button.bounds
  }

  private func buildContent(width: CGFloat) -> NSView {
    let innerWidth = width - 28

    let title = NSTextField(labelWithString: "Warmth is up here")
    title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    title.textColor = .labelColor

    let body = SettingsFormCaption(
      wrappingLabelWithString: "Click the sun icon anytime to adjust screen warmth or open Settings."
    )
    body.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    body.textColor = .secondaryLabelColor
    body.preferredMaxLayoutWidth = innerWidth
    body.setContentCompressionResistancePriority(.required, for: .vertical)

    let done = NSButton(title: "Got it", target: self, action: #selector(dismissClicked(_:)))
    done.bezelStyle = .rounded
    done.controlSize = .small
    done.bezelColor = .controlAccentColor
    done.keyEquivalent = "\r"

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let footer = NSStackView(views: [spacer, done])
    footer.orientation = .horizontal
    footer.alignment = .centerY
    footer.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

    let stack = NSStackView(views: [title, body, footer])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.setCustomSpacing(10, after: body)
    stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
    stack.translatesAutoresizingMaskIntoConstraints = false

    let root = NSView()
    root.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      stack.topAnchor.constraint(equalTo: root.topAnchor),
      stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      root.widthAnchor.constraint(equalToConstant: width),
    ])
    return root
  }

  @objc private func dismissClicked(_ sender: NSButton) {
    close()
  }
}
