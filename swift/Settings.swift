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
import CNightshift
import os
import ServiceManagement

private let settingsLog = Logger(subsystem: WarmthConstants.bundleID, category: "settings")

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

private enum SettingsPage: String, CaseIterable {
  case settings
  case about

  var title: String {
    switch self {
    case .settings: "Settings"
    case .about: "About"
    }
  }

  var symbol: String {
    switch self {
    case .settings: "slider.horizontal.3"
    case .about: "info.circle"
    }
  }

  var itemIdentifier: NSToolbarItem.Identifier {
    NSToolbarItem.Identifier(rawValue)
  }
}

private final class SettingsFlippedView: NSView {
  override var isFlipped: Bool { true }
}

private final class SettingsFormCaption: NSTextField {
  override func layout() {
    super.layout()
    let width = bounds.width
    if width > 1, abs(preferredMaxLayoutWidth - width) > 0.5 {
      preferredMaxLayoutWidth = width
      invalidateIntrinsicContentSize()
    }
  }
}

private final class SettingsDot: NSView {
  var color: NSColor = .secondaryLabelColor {
    didSet { needsDisplay = true }
  }

  override var isFlipped: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
  }
}

private final class SettingsGroupView: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let scale = window?.backingScaleFactor ?? 2
    layer?.cornerRadius = 10
    layer?.borderWidth = 1 / max(scale, 1)
    let fill = dark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.035)
    let border = dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.07)
    layer?.backgroundColor = fill.cgColor
    layer?.borderColor = border.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

private final class TintSwatch: NSControl {
  var tint: BarTint = .accent
  var chosen = false {
    didSet {
      setAccessibilityValue(chosen ? 1 : 0)
      needsDisplay = true
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    setAccessibilityValue(0)
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    setAccessibilityValue(0)
  }

  override var acceptsFirstResponder: Bool { true }

  override var focusRingMaskBounds: NSRect { bounds }

  override func drawFocusRingMask() {
    NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
  }

  override func accessibilityPerformPress() -> Bool {
    sendAction(action, to: target)
    return true
  }

  override func keyDown(with event: NSEvent) {
    if event.charactersIgnoringModifiers == " "
      || event.keyCode == UInt16(kVK_Return)
      || event.keyCode == UInt16(kVK_ANSI_KeypadEnter)
    {
      sendAction(action, to: target)
    } else {
      super.keyDown(with: event)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: chosen ? 4 : 2, dy: chosen ? 4 : 2))
    barFillColor(tint).setFill()
    circle.fill()
    if chosen {
      let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
      ring.lineWidth = 2
      NSColor.labelColor.setStroke()
      ring.stroke()
    }
  }

  override func mouseDown(with event: NSEvent) {
    sendAction(action, to: target)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

private final class TintChooser: NSStackView {
  var onPick: ((BarTint) -> Void)?
  private let accentLabel = NSTextField(labelWithString: "macOS Accent")
  private let well = NSColorWell()
  private var swatches: [TintSwatch] = []
  private var syncing = false
  private var customChosen = false
  private var custom = BarTint.custom(red: 0, green: 122, blue: 255)

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    orientation = .horizontal
    alignment = .bottom
    distribution = .fill
    spacing = 4
    setContentHuggingPriority(.defaultLow, for: .horizontal)
    accentLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    accentLabel.textColor = .secondaryLabelColor
    accentLabel.setAccessibilityLabel("macOS accent color")
    accentLabel.setContentHuggingPriority(.required, for: .horizontal)
    let accent = NSStackView(views: [accentLabel, swatch(for: .accent)])
    accent.orientation = .horizontal
    accent.alignment = .centerY
    accent.spacing = 4
    accent.setContentHuggingPriority(.required, for: .horizontal)
    let lead = NSView()
    lead.translatesAutoresizingMaskIntoConstraints = false
    lead.setContentHuggingPriority(.init(1), for: .horizontal)
    lead.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addArrangedSubview(lead)
    addArrangedSubview(accent)
    let rule = hairline()
    addArrangedSubview(rule)
    setCustomSpacing(8, after: accent)
    setCustomSpacing(8, after: rule)
    var lastPrimary: NSView?
    for primary in BarPrimary.allCases {
      let item = swatch(for: .primary(primary))
      addArrangedSubview(item)
      lastPrimary = item
    }
    let customRule = hairline()
    addArrangedSubview(customRule)
    if let lastPrimary {
      setCustomSpacing(8, after: lastPrimary)
    }
    setCustomSpacing(8, after: customRule)
    well.colorWellStyle = .minimal
    well.color = barFillColor(custom)
    well.target = self
    well.action = #selector(wellPicked(_:))
    well.setAccessibilityLabel("Custom color")
    well.translatesAutoresizingMaskIntoConstraints = false
    well.widthAnchor.constraint(equalToConstant: 28).isActive = true
    well.heightAnchor.constraint(equalToConstant: 28).isActive = true
    well.setContentHuggingPriority(.required, for: .horizontal)
    well.setContentCompressionResistancePriority(.required, for: .horizontal)
    let customLabel = NSTextField(labelWithString: "Custom")
    customLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    customLabel.textColor = .secondaryLabelColor
    customLabel.alignment = .center
    customLabel.lineBreakMode = .byClipping
    customLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    let customColumn = NSStackView(views: [customLabel, well])
    customColumn.orientation = .vertical
    customColumn.alignment = .centerX
    customColumn.spacing = 2
    customColumn.setContentHuggingPriority(.required, for: .horizontal)
    addArrangedSubview(customColumn)
    let trail = NSView()
    trail.translatesAutoresizingMaskIntoConstraints = false
    trail.setContentHuggingPriority(.init(1), for: .horizontal)
    trail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addArrangedSubview(trail)
    lead.widthAnchor.constraint(equalTo: trail.widthAnchor).isActive = true
    show(.accent)
  }

  private func hairline() -> NSView {
    let rule = MenuHairline(frame: .zero)
    rule.translatesAutoresizingMaskIntoConstraints = false
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(rule)
    NSLayoutConstraint.activate([
      rule.widthAnchor.constraint(equalToConstant: 1),
      rule.heightAnchor.constraint(equalToConstant: 18),
      box.widthAnchor.constraint(equalToConstant: 1),
      box.heightAnchor.constraint(equalToConstant: 28),
      rule.centerXAnchor.constraint(equalTo: box.centerXAnchor),
      rule.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    box.setContentHuggingPriority(.required, for: .horizontal)
    box.setContentCompressionResistancePriority(.required, for: .horizontal)
    return box
  }

  private func swatch(for tint: BarTint) -> TintSwatch {
    let swatch = TintSwatch(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    swatch.tint = tint
    swatch.target = self
    swatch.action = #selector(swatchPicked(_:))
    swatch.setAccessibilityLabel(barTintTitle(tint))
    swatch.translatesAutoresizingMaskIntoConstraints = false
      swatch.widthAnchor.constraint(equalToConstant: 28).isActive = true
      swatch.heightAnchor.constraint(equalToConstant: 28).isActive = true
    swatches.append(swatch)
    return swatch
  }

  required init?(coder: NSCoder) {
    return nil
  }

  var isWellActive: Bool { well.isActive }

  func show(_ tint: BarTint) {
    syncing = true
    if case .custom = tint {
      custom = tint
      if !well.isActive {
        well.color = barFillColor(tint)
      }
    }
    for swatch in swatches {
      swatch.chosen = swatch.tint == tint
    }
    if case .custom = tint {
      customChosen = true
    } else {
      customChosen = false
    }
    updateWellBorder()
    syncing = false
  }

  private func updateWellBorder() {
    well.wantsLayer = true
    well.layer?.cornerRadius = 14
    well.layer?.borderWidth = customChosen ? 2 : 0
    effectiveAppearance.performAsCurrentDrawingAppearance {
      well.layer?.borderColor = NSColor.labelColor.cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateWellBorder()
  }

  @objc private func swatchPicked(_ sender: TintSwatch) {
    well.deactivate()
    show(sender.tint)
    onPick?(sender.tint)
  }

  @objc private func wellPicked(_ sender: NSColorWell) {
    if syncing { return }
    guard let color = sender.color.usingColorSpace(.sRGB) else { return }
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let tint = BarTint.custom(
      red: min(255, max(0, Int((red * 255).rounded()))),
      green: min(255, max(0, Int((green * 255).rounded()))),
      blue: min(255, max(0, Int((blue * 255).rounded())))
    )
    if customChosen && custom == tint { return }
    syncing = true
    custom = tint
    customChosen = true
    for swatch in swatches {
      swatch.chosen = false
    }
    updateWellBorder()
    syncing = false
    onPick?(tint)
  }
}

@MainActor
final class SettingsController: NSObject, NSWindowDelegate, NSToolbarDelegate {
  private var window: NSWindow?
  private var facade: MenuFacade?
  private var onIntent: ((MenuIntent) -> Void)?
  var onRefresh: (() -> Void)?
  private var page: SettingsPage = .settings
  private let pages = NSView()
  private var pageViews: [SettingsPage: NSView] = [:]

  private let loginSwitch = NSSwitch()
  private let warmthSwitch = NSSwitch()
  private let cycleSwitch = NSSwitch()
  private let tintChooser = TintChooser()
  private let schedulePopup = NSPopUpButton()
  private let hoursLabel = NSTextField(labelWithString: "—")
  private let maxSlider = ReleaseSlider(value: Double(WarmthConstants.sliderMidpoint), minValue: 1, maxValue: 100, target: nil, action: nil)
  private let maxValue = NSTextField(labelWithString: "—")
  private let maxCaption = SettingsFormCaption(wrappingLabelWithString: "")
  private let fullPicker = NSDatePicker()
  private let fullCaption = SettingsFormCaption(wrappingLabelWithString: "")
  private let unlockButton = NSButton(title: "Unlock…", target: nil, action: nil)
  private var shortcutButtons: [NSButton] = []
  private var shortcutNotes: [NSTextField] = []
  private var shortcutDots: [SettingsDot] = []
  private let licenseStatus = NSTextField(labelWithString: "Not active")
  private var licenseDot: SettingsDot?
  private var licensePitch: NSTextField?
  private let buyButton = NSButton(title: "Buy", target: nil, action: nil)
  private var licenseCheckout: NSTextField?
  private let redeemField = NSTextField()
  private let redeemButton = NSButton(title: "Activate", target: nil, action: nil)
  private var redeemRow: NSView?
  private var redeemGeneration = 0
  private let addMacButton = NSButton(title: "Add a Mac", target: nil, action: nil)
  private let seatCode = NSTextField(labelWithString: "")
  private var addSection: NSView?
  // Same width as the Settings cards, centered on both pages.
  private static let cardWidth: CGFloat = 480
  private var cardWidth: CGFloat { Self.cardWidth }
  private let updateAuto = NSButton(checkboxWithTitle: "Automatically Check For Updates", target: nil, action: nil)
  private let updateLast = NSTextField(labelWithString: "Last check: Never")
  private let updateStatus = NSTextField(labelWithString: "Not checked yet.")
  private var updateDownload: NSButton?
  private var updateCheckButton: NSButton?
  private var updateChecking = false
  private var updateStanding: UpdateLine = .notCheckedYet
  private var variantPopover: NSPopover?
  private var recordingIndex: Int?
  private var recordNote: String?
  nonisolated(unsafe) private var keyMonitor: Any?

  deinit {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
    }
  }
  // Checkout in flight. Refresh keeps "Waiting for checkout…" while unlicensed.
  private var licenseHeld: LicenseLine?
  private var licenseNotice: LicenseLine?
  private var licenseNoticeExpiresAt: Date?
  private var seatNotice: LicenseLine?
  private var seatNoticeExpiresAt: Date?
  private var pendingTint: BarTint?
  private var tintSaveWork: DispatchWorkItem?
  var isVisible: Bool { window?.isVisible == true }
  private var checkoutPollGeneration = 0
  private var addMacGeneration = 0
  private var buttonLinks: [ObjectIdentifier: String] = [:]
  private var checkoutInitialUntil: String?
  private let rampProBadge = ProBadge(frame: .zero)
  // Setting the Full at picker to the ramp's minute must not save it.
  private var refreshing = false

  func show(facade: MenuFacade?, onIntent: @escaping (MenuIntent) -> Void) {
    self.facade = facade
    self.onIntent = onIntent
    if window == nil {
      window = makeWindow()
    }
    refresh(facade?.snapshot() ?? .unavailable, force: true)
    NSApp.setActivationPolicy(.regular)
    installSettingsMenu()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    if page == .about {
      checkForUpdates(manual: false)
    }
  }

  func deminiaturizeIfOpen() {
    guard let window, window.isMiniaturized else { return }
    window.deminiaturize(nil)
    window.makeKeyAndOrderFront(nil)
  }

  func refresh(_ snapshot: MenuSnapshot, force: Bool = false) {
    guard let window, force || window.isVisible else { return }
    refreshing = true
    defer { refreshing = false }
    loginSwitch.state = loginOn() ? .on : .off
    warmthSwitch.state = (facade?.showWarmthInBar ?? menuBarWarmthShown()) ? .on : .off
    cycleSwitch.state = hourCycleIs24() ? .on : .off
    let tint = barTint()
    tintChooser.show(tint)
    maxSlider.barFill = barFillColor(tint)

    let known = facade != nil && snapshot.warmth != .unavailable
    schedulePopup.isEnabled = known
    if let item = schedulePopup.menu?.item(withTag: snapshot.schedule.rawValue) {
      schedulePopup.select(item)
    }
    hoursLabel.stringValue = scheduleHoursText(snapshot.schedule, hours: snapshot.customHours)

    let paid = snapshot.rampLicensed
    maxSlider.isEnabled = paid
    maxCaption.stringValue = paid ? "Warmest the ramp gets." : "Warmth Pro."
    if snapshot.maxPercent >= 1 {
      if maxSlider.integerValue != snapshot.maxPercent {
        maxSlider.integerValue = snapshot.maxPercent
      }
      maxValue.stringValue = "\(snapshot.maxPercent)%"
    } else {
      maxValue.stringValue = "—"
    }
    unlockButton.isHidden = paid
    rampProBadge.isHidden = paid
    let custom = snapshot.schedule == .custom
    fullPicker.isEnabled = paid && custom
    if !paid {
      fullCaption.stringValue = "Warmth Pro."
    } else if !custom {
      fullCaption.stringValue = "Needs a Custom schedule."
    } else {
      fullCaption.stringValue = "When warmth reaches Max."
    }
    let shownMinute = snapshot.fullAtMinute ?? minute(of: Date())
    fullPicker.locale = WarmthConstants.clockLocale(is24Hour: hourCycleIs24())
    if pickerMinute(of: fullPicker.dateValue) != shownMinute, let date = pickerDate(minute: shownMinute) {
      fullPicker.dateValue = date
    }
    showLicense()
    showShortcuts()
  }

  func windowWillClose(_ notification: Notification) {
    flushPendingTint()
    checkoutPollGeneration += 1
    addMacGeneration += 1
    redeemGeneration += 1
    addMacButton.isEnabled = true
    redeemButton.isEnabled = true
    redeemField.stringValue = ""
    licenseHeld = nil
    licenseNotice = nil
    licenseNoticeExpiresAt = nil
    seatNotice = nil
    seatNoticeExpiresAt = nil
    seatCode.isHidden = true
    seatCode.stringValue = ""
    buyButton.isEnabled = true
    variantPopover?.close()
    stopRecording(resume: true)
    if NSColorPanel.sharedColorPanelExists {
      NSColorPanel.shared.close()
    }
    NSApp.setActivationPolicy(.accessory)
  }

  func windowDidResignKey(_ notification: Notification) {
    if recordingIndex != nil {
      stopRecording(resume: true)
    }
  }

  private func makeWindow() -> NSWindow {
    buildPages()
    let contentController = NSViewController()
    contentController.view = pages

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.contentViewController = contentController
    window.setContentSize(NSSize(width: 680, height: 600))
    window.contentMinSize = NSSize(width: 640, height: 520)
    window.identifier = NSUserInterfaceItemIdentifier("WarmthSettings")
    window.title = "Warmth Settings"
    window.titlebarAppearsTransparent = false
    window.toolbarStyle = .preference
    window.titlebarSeparatorStyle = .line
    let toolbar = NSToolbar(identifier: "WarmthSettingsToolbar")
    toolbar.delegate = self
    toolbar.displayMode = .iconAndLabel
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.canHide = false
    window.delegate = self
    window.center()
    show(page: .settings)
    window.toolbar?.selectedItemIdentifier = SettingsPage.settings.itemIdentifier
    return window
  }

  private func buildPages() {
    wireControls()
    let less = NSTextField(labelWithString: "Less Warm")
    less.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    less.textColor = .secondaryLabelColor
    let more = NSTextField(labelWithString: "More Warm")
    more.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    more.textColor = .secondaryLabelColor
    maxValue.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    maxValue.textColor = .secondaryLabelColor
    maxValue.alignment = .right
    maxValue.widthAnchor.constraint(equalToConstant: 40).isActive = true
    maxSlider.commitsOnRelease = true
    maxSlider.isContinuous = true
    let sliderWidth = max(80, floor(480 - 20 - less.fittingSize.width - more.fittingSize.width - 40 - 24))
    maxSlider.widthAnchor.constraint(equalToConstant: sliderWidth).isActive = true
    let maxLine = NSStackView(views: [less, maxSlider, more, maxValue])
    maxLine.orientation = .horizontal
    maxLine.alignment = .centerY
    maxLine.spacing = 8
    pageViews[.settings] = scroll(sections: [
      section("Startup", rows: [
        row("Open at login", caption: "Starts when you log in.", control: loginSwitch),
      ]),
      section("Menu bar", rows: [
        row("Show percent", caption: "Warmth percent next to the icon. Hides after a few seconds.", control: warmthSwitch),
      ]),
      section("Color", rows: [
        row("Bars and icon", caption: "One color for the bars and the icon.", control: tintChooser, below: true),
      ]),
      section("Clock", rows: [
        row("24-hour time", caption: "Full at uses 24-hour time.", control: cycleSwitch),
      ]),
      section("Notifications", rows: [
        row("Notification style", caption: "Choose Alerts to keep banners up.", control: push("Open…", #selector(openNotifications(_:)), "Open Notification settings")),
      ]),
      section("Schedule", rows: [
        row("Schedule", caption: "Custom uses your hours.", control: schedulePopup),
        row("Hours", caption: "Set in System Settings › Displays.", control: hoursControl(), verticalPadding: 18),
      ]),
      section("Evening Ramp", accessory: rampProBadge, rows: [
        maxRow(maxLine),
        row("Full at", captionView: fullCaption, control: fullPicker),
      ], footer: "Glides to Max throughout the day and reaches it at the time you set."),
      keyboardSection(),
    ])
    pageViews[.about] = aboutPage()
  }

  private func wireControls() {
    loginSwitch.target = self
    loginSwitch.action = #selector(loginChanged(_:))
    warmthSwitch.target = self
    warmthSwitch.action = #selector(warmthChanged(_:))
    cycleSwitch.target = self
    cycleSwitch.action = #selector(cycleChanged(_:))
    tintChooser.onPick = { [weak self] tint in
      self?.saveTint(tint)
    }
    for mode in [ScheduleMode.off, .custom, .sunsetToSunrise] {
      schedulePopup.addItem(withTitle: modeTitle(mode))
      schedulePopup.lastItem?.tag = mode.rawValue
    }
    schedulePopup.target = self
    schedulePopup.action = #selector(scheduleChanged(_:))
    maxSlider.target = self
    maxSlider.action = #selector(maxChanged(_:))
    fullPicker.datePickerStyle = .textFieldAndStepper
    fullPicker.datePickerElements = .hourMinute
    fullPicker.datePickerMode = .single
    fullPicker.isBezeled = true
    let calendar = pickerCalendar()
    fullPicker.calendar = calendar
    fullPicker.timeZone = calendar.timeZone
    fullPicker.dateValue = pickerReferenceDay
    fullPicker.target = self
    fullPicker.action = #selector(fullAtChanged(_:))
    unlockButton.target = self
    unlockButton.action = #selector(showLicensePage(_:))
    unlockButton.bezelStyle = .rounded
    unlockButton.setContentHuggingPriority(.required, for: .horizontal)
    unlockButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    buyButton.target = self
    buyButton.action = #selector(buy(_:))
    buyButton.bezelStyle = .rounded
    redeemField.placeholderString = "Activation or join code"
    redeemField.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    redeemField.usesSingleLineMode = true
    redeemField.target = self
    redeemField.action = #selector(redeemCode(_:))
    redeemField.setAccessibilityLabel("Activation or join code")
    redeemButton.target = self
    redeemButton.action = #selector(redeemCode(_:))
    redeemButton.bezelStyle = .rounded
    addMacButton.target = self
    addMacButton.action = #selector(addMac(_:))
    addMacButton.bezelStyle = .rounded
    seatCode.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    seatCode.isSelectable = true
  }

  private func show(page: SettingsPage) {
    if page != .settings, recordingIndex != nil {
      stopRecording(resume: true)
    }
    self.page = page
    for (candidate, view) in pageViews {
      view.isHidden = candidate != page
      if view.superview == nil {
        view.translatesAutoresizingMaskIntoConstraints = false
        pages.addSubview(view)
        NSLayoutConstraint.activate([
          view.leadingAnchor.constraint(equalTo: pages.leadingAnchor),
          view.trailingAnchor.constraint(equalTo: pages.trailingAnchor),
          view.topAnchor.constraint(equalTo: pages.topAnchor),
          view.bottomAnchor.constraint(equalTo: pages.bottomAnchor),
        ])
      }
    }
    window?.toolbar?.selectedItemIdentifier = page.itemIdentifier
    if page == .about {
      checkForUpdates(manual: false)
    }
  }

  @objc private func showPageFromToolbar(_ sender: NSToolbarItem) {
    guard let page = SettingsPage(rawValue: sender.itemIdentifier.rawValue) else { return }
    show(page: page)
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    SettingsPage.allCases.map(\.itemIdentifier)
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    SettingsPage.allCases.map(\.itemIdentifier)
  }

  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    SettingsPage.allCases.map(\.itemIdentifier)
  }

  func toolbar(
    _ toolbar: NSToolbar,
    itemForItemIdentifier identifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard let page = SettingsPage(rawValue: identifier.rawValue) else { return nil }
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.label = page.title
    item.paletteLabel = page.title
    item.toolTip = page.title
    item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.title)
    item.target = self
    item.action = #selector(showPageFromToolbar(_:))
    return item
  }

  private func flushPendingTint() {
    tintSaveWork?.cancel()
    tintSaveWork = nil
    guard let tint = pendingTint else { return }
    pendingTint = nil
    guard menuBarSetTint(tint) else {
      tintChooser.show(barTint())
      return
    }
    onRefresh?()
  }

  private func saveTint(_ tint: BarTint) {
    maxSlider.barFill = barFillColor(tint)
    if tintChooser.isWellActive {
      pendingTint = tint
      tintSaveWork?.cancel()
      let work = DispatchWorkItem { [weak self] in
        self?.flushPendingTint()
      }
      tintSaveWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
      return
    }
    tintSaveWork?.cancel()
    tintSaveWork = nil
    pendingTint = nil
    guard menuBarSetTint(tint) else {
      tintChooser.show(barTint())
      return
    }
    onRefresh?()
  }

  @objc private func loginChanged(_ sender: NSSwitch) {
    let want = sender.state == .on
    let service = SMAppService.mainApp
    do {
      if want {
        try service.register()
      } else {
        try service.unregister()
      }
    } catch {
      settingsLog.error("SMAppService \(want ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
    }
    if service.status == .requiresApproval {
      settingsLog.info("SMAppService requires approval in Login Items")
    }
    sender.state = loginOn() ? .on : .off
  }

  @objc private func warmthChanged(_ sender: NSSwitch) {
    let shown = sender.state == .on
    guard menuBarSetWarmthShown(shown) else {
      sender.state = menuBarWarmthShown() ? .on : .off
      return
    }
    facade?.showWarmthInBar = shown
    onRefresh?()
  }

  @objc private func cycleChanged(_ sender: NSSwitch) {
    let cycle = sender.state == .on ? 24 : 12
    if !writeHourCycle(Int32(cycle)) {
      sender.state = hourCycleIs24() ? .on : .off
    }
    if let snapshot = facade?.snapshot() {
      refresh(snapshot)
    }
  }

  @objc private func scheduleChanged(_ sender: NSPopUpButton) {
    guard let mode = ScheduleMode(rawValue: sender.selectedTag()) else { return }
    onIntent?(.setSchedule(mode))
  }

  @objc private func maxChanged(_ sender: ReleaseSlider) {
    let value = sender.snapToMid()
    maxValue.stringValue = "\(value)%"
    guard sender.shouldCommit else { return }
    onIntent?(.setMax(value))
  }

  @objc private func fullAtChanged(_ sender: NSDatePicker) {
    guard !refreshing else { return }
    onIntent?(.setFullAt(pickerMinute(of: sender.dateValue)))
  }

  @objc private func showLicensePage(_ sender: NSButton) {
    show(page: .about)
  }

  @objc private func openNotifications(_ sender: NSButton) {
    openAllowed("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
  }

  @objc private func openNightShift(_ sender: NSButton) {
    openAllowed("x-apple.systempreferences:com.apple.Displays-Settings.extension?nightShift")
  }

  @objc private func openLink(_ sender: NSButton) {
    guard let link = buttonLinks[ObjectIdentifier(sender)] else { return }
    openAllowed(link)
  }

  @objc private func buy(_ sender: NSButton) {
    sender.isEnabled = false
    checkoutPollGeneration += 1
    addMacGeneration += 1
    addMacButton.isEnabled = true
    let generation = checkoutPollGeneration
    checkoutInitialUntil = rampPaidLicensed() ? (rampLicenseUntil() as String?) : nil
    licenseHeld = .waitingForCheckout
    licenseNotice = nil
    licenseNoticeExpiresAt = nil
    seatNotice = nil
    seatNoticeExpiresAt = nil
    applyLicenseLine(.waitingForCheckout)
    WarmthConstants.licenseQueue.async { [weak self] in
      var openURL: NSString?
      var stdoutLine: NSString?
      var stderrLine: NSString?
      let code = rampBeginPurchase(&openURL, &stdoutLine, &stderrLine)
      let url = openURL as String?
      let message = stderrLine as String?
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          self?.finishPurchase(
            code: Int(code),
            url: url,
            message: message,
            generation: generation
          )
        }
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

  private func stopRecording(resume: Bool) {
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

  private func finishPurchase(
    code: Int,
    url: String?,
    message: String?,
    generation: Int
  ) {
    guard generation == checkoutPollGeneration else { return }
    buyButton.isEnabled = true
    var openFailed = false
    if code == 0 {
      licenseHeld = nil
      licenseNotice = nil
      licenseNoticeExpiresAt = nil
      checkoutInitialUntil = nil
      if let onRefresh {
        onRefresh()
      } else if let snapshot = facade?.snapshot() {
        refresh(snapshot)
      }
      return
    } else if code == 1, let url {
      if openAllowed(url) {
        pollCheckoutLicense(generation: generation, remaining: 90)
      } else {
        licenseHeld = nil
        checkoutInitialUntil = nil
        openFailed = true
      }
    } else {
      licenseHeld = nil
      checkoutInitialUntil = nil
    }
    if openFailed {
      licenseNotice = .notice("Couldn't open checkout.", .orange)
      licenseNoticeExpiresAt = Date().addingTimeInterval(30)
    } else if code == 2, let message, !message.isEmpty {
      licenseNotice = .notice(message, .orange)
      licenseNoticeExpiresAt = Date().addingTimeInterval(30)
    }
    if let snapshot = facade?.snapshot() {
      refresh(snapshot)
    }
    if let licenseNotice {
      applyLicenseLine(licenseNotice)
    }
  }

  private func checkoutCompleted() -> Bool {
    guard rampPaidLicensed() else { return false }
    guard let initial = checkoutInitialUntil else { return true }
    return (rampLicenseUntil() as String?) != initial
  }

  private func pollCheckoutLicense(generation: Int, remaining: Int) {
    guard generation == checkoutPollGeneration, licenseHeld == .waitingForCheckout else { return }
    if checkoutCompleted() {
      licenseHeld = nil
      checkoutInitialUntil = nil
      if let onRefresh {
        onRefresh()
      } else if let snapshot = facade?.snapshot() {
        refresh(snapshot)
      }
      return
    }
    guard remaining > 0 else {
      licenseHeld = nil
      checkoutInitialUntil = nil
      if let snapshot = facade?.snapshot() {
        refresh(snapshot)
      }
      return
    }
    WarmthConstants.licenseQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
      var stdoutLine: NSString?
      var stderrLine: NSString?
      let got = Int(rampTakeLicenseUpdate(&stdoutLine, &stderrLine))
      let err = stderrLine as String?
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, generation == self.checkoutPollGeneration else { return }
          if got == 0 || self.checkoutCompleted() {
            self.licenseHeld = nil
            self.licenseNotice = nil
            self.licenseNoticeExpiresAt = nil
            self.checkoutInitialUntil = nil
            if let onRefresh = self.onRefresh {
              onRefresh()
            } else if let snapshot = self.facade?.snapshot() {
              self.refresh(snapshot)
            }
            return
          }
          if got == 2 {
            self.licenseHeld = nil
            self.checkoutInitialUntil = nil
            if let err, !err.isEmpty {
              self.licenseNotice = .notice(err, .orange)
              self.licenseNoticeExpiresAt = Date().addingTimeInterval(30)
            }
            if let snapshot = self.facade?.snapshot() {
              self.refresh(snapshot)
            }
            if let notice = self.licenseNotice {
              self.applyLicenseLine(notice)
            }
            return
          }
          self.pollCheckoutLicense(generation: generation, remaining: remaining - 1)
        }
      }
    }
  }

  private func applyLicenseLine(_ line: LicenseLine) {
    licenseStatus.stringValue = licenseLineText(line)
    licenseStatus.textColor = licenseLineColor(line)
    licenseDot?.color = licenseStatus.textColor ?? .secondaryLabelColor
  }

  private func licenseLineColor(_ line: LicenseLine) -> NSColor {
    switch licenseLineTone(line) {
    case .secondary:
      .secondaryLabelColor
    case .orange:
      .systemOrange
    case .green:
      .systemGreen
    }
  }

  private func showLicense() {
    if let exp = licenseNoticeExpiresAt, Date() >= exp {
      licenseNotice = nil
      licenseNoticeExpiresAt = nil
    }
    if let exp = seatNoticeExpiresAt, Date() >= exp {
      seatNotice = nil
      seatNoticeExpiresAt = nil
      seatCode.stringValue = ""
      seatCode.isHidden = true
    }
    let paid = rampPaidLicensed()
    let rawUntil = rampLicenseUntil() as String?
    let until = rawUntil == "9999-12-31" ? nil : rawUntil.map(licenseDay)
    let soon = rampLicenseRenewingSoon()
    let trialDays = Int(rampTrialDaysLeft())
    let trialEnded = !paid && trialDays == 0 && rampTrialStarted()
    if paid && checkoutCompleted() {
      licenseHeld = nil
      licenseNotice = nil
      licenseNoticeExpiresAt = nil
      checkoutInitialUntil = nil
    }
    let line: LicenseLine
    if licenseHeld == .waitingForCheckout {
      line = .waitingForCheckout
    } else if !paid, let licenseNotice {
      line = licenseNotice
    } else if paid, let seatNotice {
      line = seatNotice
    } else {
      line = licenseLineToShow(
        licensed: paid,
        until: until,
        renewingSoon: soon,
        trialDaysLeft: trialDays,
        trialEnded: trialEnded,
        held: licenseHeld
      )
    }
    applyLicenseLine(line)
    licensePitch?.isHidden = paid
    let showBuy = !paid || soon
    buyButton.isHidden = !showBuy
    licenseCheckout?.isHidden = !showBuy
    redeemRow?.isHidden = paid
    buyButton.title = (paid && soon) ? "Renew" : "Buy"
    let macs = otherMacsShown(licensed: paid)
    addSection?.isHidden = !macs.addAnother
    if !paid {
      seatNotice = nil
      seatCode.isHidden = true
      seatCode.stringValue = ""
    }
  }

  private func showShortcuts() {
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

  private func hoursControl() -> NSView {
    hoursLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    let change = push("Change…", #selector(openNightShift(_:)), "Change hours in System Settings")
    let line = NSStackView(views: [hoursLabel, change])
    line.orientation = .horizontal
    line.spacing = 10
    return line
  }

  // Unlock sits at the top right of the card, beside Max. The slider stays full width below.
  private func maxRow(_ slider: NSView) -> NSView {
    let name = NSTextField(labelWithString: "Max")
    name.font = .systemFont(ofSize: NSFont.systemFontSize)
    name.setContentHuggingPriority(.required, for: .horizontal)
    maxCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    maxCaption.textColor = .secondaryLabelColor
    maxCaption.preferredMaxLayoutWidth = 300
    let words = NSStackView(views: [name, maxCaption])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    words.setContentHuggingPriority(.required, for: .horizontal)
    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let head = NSStackView(views: [words, spacer, unlockButton])
    head.orientation = .horizontal
    head.alignment = .centerY
    head.spacing = 12
    hug(slider)
    maxSlider.setAccessibilityLabel("Max")
    let line = NSStackView(views: [head, slider])
    line.orientation = .vertical
    line.alignment = .leading
    line.spacing = 8
    line.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
    line.translatesAutoresizingMaskIntoConstraints = false
    head.widthAnchor.constraint(equalToConstant: 460).isActive = true
    slider.widthAnchor.constraint(equalTo: head.widthAnchor).isActive = true
    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      line.topAnchor.constraint(equalTo: row.topAnchor),
      line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: 480),
    ])
    return row
  }

  private func keyboardSection() -> NSView {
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

  private func licenseSections() -> [NSView] {
    let name = NSTextField(labelWithString: "Warmth Pro")
    name.font = .systemFont(ofSize: 22, weight: .semibold)
    let licenseDot = SettingsDot(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
    licenseDot.translatesAutoresizingMaskIntoConstraints = false
    licenseDot.widthAnchor.constraint(equalToConstant: 8).isActive = true
    licenseDot.heightAnchor.constraint(equalToConstant: 8).isActive = true
    licenseDot.color = licenseStatus.textColor ?? .secondaryLabelColor
    self.licenseDot = licenseDot
    let state = NSStackView(views: [licenseDot, licenseStatus])
    state.orientation = .horizontal
    state.alignment = .centerY
    state.spacing = 6
    let icon = NSImageView(image: settingsTile(size: 96))
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.imageScaling = .scaleNone
    NSLayoutConstraint.activate([
      icon.widthAnchor.constraint(equalToConstant: 96),
      icon.heightAnchor.constraint(equalToConstant: 96),
    ])
    buyButton.setContentHuggingPriority(.required, for: .horizontal)
    buyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    let textWidth = cardWidth - 20 - 96 - 16
    let about = SettingsFormCaption(wrappingLabelWithString: "Unlock your evening ramp today")
    about.font = .systemFont(ofSize: NSFont.systemFontSize)
    about.textColor = .secondaryLabelColor
    about.alignment = .left
    about.preferredMaxLayoutWidth = textWidth
    about.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
    licensePitch = about
    let checkout = NSTextField(labelWithString: "Opens Stripe checkout in your browser.")
    checkout.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    checkout.textColor = .secondaryLabelColor
    checkout.alignment = .left
    licenseCheckout = checkout
    redeemField.translatesAutoresizingMaskIntoConstraints = false
    redeemField.widthAnchor.constraint(equalToConstant: 170).isActive = true
    redeemButton.setContentHuggingPriority(.required, for: .horizontal)
    let redeem = NSStackView(views: [redeemField, redeemButton])
    redeem.orientation = .horizontal
    redeem.alignment = .centerY
    redeem.spacing = 8
    redeemRow = redeem
    let summary = aboutFinePrint("""
      Change your screen warmth from the menu bar or the command line. \
      Set a max intensity value that ramps up to your warmth climax in Pro.
      """)
    summary.alignment = .left
    summary.preferredMaxLayoutWidth = textWidth
    summary.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
    let tail = aboutTail()
    let copy = NSStackView(views: [name, about, state, summary, buyButton, checkout, redeem, tail.report, tail.legal, tail.meta])
    copy.orientation = .vertical
    copy.alignment = .leading
    copy.spacing = 6
    copy.setCustomSpacing(4, after: name)
    copy.setCustomSpacing(10, after: summary)
    copy.setCustomSpacing(4, after: buyButton)
    copy.setCustomSpacing(10, after: checkout)
    copy.setCustomSpacing(16, after: redeem)
    copy.setCustomSpacing(16, after: tail.legal)
    copy.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
    let identity = NSStackView(views: [icon, copy])
    identity.orientation = .horizontal
    identity.alignment = .top
    identity.spacing = 16
    identity.widthAnchor.constraint(equalToConstant: cardWidth - 20).isActive = true
    let column = NSStackView(views: [identity])
    column.orientation = .vertical
    column.alignment = .leading
    column.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    column.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
    column.setContentHuggingPriority(.required, for: .horizontal)
    column.setContentCompressionResistancePriority(.required, for: .horizontal)
    let top = column
    seatCode.isHidden = true
    let addControls = NSStackView(views: [addMacButton, seatCode])
    addControls.orientation = .vertical
    addControls.alignment = .trailing
    addControls.spacing = 6
    let add = row(
      "Another Mac",
      caption: "Enter this code in Settings › About on the other Mac (or warmth license <code>). Lasts 15 minutes.",
      control: addControls,
      width: cardWidth
    )
    let adding = section("Other Macs", rows: [add], footer: "One purchase covers 3 Macs.", width: cardWidth)
    addSection = adding
    adding.setContentHuggingPriority(.required, for: .horizontal)
    adding.setContentCompressionResistancePriority(.required, for: .horizontal)
    adding.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
    return [
      top,
      adding,
    ]
  }

  @objc private func redeemCode(_ sender: Any?) {
    let raw = redeemField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard rampSeatCodeWellFormed(raw) else {
      let notice = LicenseLine.notice("Enter a 10-character code.", .orange)
      licenseNotice = notice
      licenseNoticeExpiresAt = Date().addingTimeInterval(30)
      applyLicenseLine(notice)
      return
    }
    redeemButton.isEnabled = false
    redeemGeneration += 1
    let generation = redeemGeneration
    WarmthConstants.licenseQueue.async { [weak self] in
      var stdoutLine: NSString?
      var stderrLine: NSString?
      let result = rampRedeemSeatCode(raw, &stdoutLine, &stderrLine)
      let message = stderrLine as String?
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          self?.finishRedeem(generation: generation, ok: result == 0, message: message)
        }
      }
    }
  }

  private func finishRedeem(generation: Int, ok: Bool, message: String?) {
    guard generation == redeemGeneration else { return }
    redeemButton.isEnabled = true
    if ok {
      redeemField.stringValue = ""
      licenseHeld = nil
      licenseNotice = nil
      licenseNoticeExpiresAt = nil
      checkoutInitialUntil = nil
      if let onRefresh {
        onRefresh()
      } else if let snapshot = facade?.snapshot() {
        refresh(snapshot)
      }
      return
    }
    let text = (message?.isEmpty == false ? message! : "That code wasn't accepted.")
    let notice = LicenseLine.notice(text, .orange)
    licenseNotice = notice
    licenseNoticeExpiresAt = Date().addingTimeInterval(30)
    applyLicenseLine(notice)
  }

  @objc private func addMac(_ sender: NSButton) {
    sender.isEnabled = false
    addMacGeneration += 1
    let generation = addMacGeneration
    WarmthConstants.licenseQueue.async { [weak self] in
      var code: NSString?
      var stderrLine: NSString?
      let result = rampMintSeatCode(&code, &stderrLine)
      let text = code as String?
      let message = stderrLine as String?
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          self?.finishAddMac(generation: generation, ok: result == 0, code: text, message: message)
        }
      }
    }
  }

  private func finishAddMac(generation: Int, ok: Bool, code: String?, message: String?) {
    guard generation == addMacGeneration else { return }
    addMacButton.isEnabled = true
    if ok, let code, !code.isEmpty {
      seatCode.stringValue = code
      seatCode.isHidden = false
      let notice = LicenseLine.notice("Use this code on the other Mac.", .secondary)
      seatNotice = notice
      seatNoticeExpiresAt = Date().addingTimeInterval(15 * 60)
      applyLicenseLine(notice)
      return
    }
    seatCode.stringValue = ""
    seatCode.isHidden = true
    seatNoticeExpiresAt = Date().addingTimeInterval(30)
    let text = (message?.isEmpty == false ? message! : "Couldn't create a join code.")
    let notice = LicenseLine.notice(text, .orange)
    seatNotice = notice
    applyLicenseLine(notice)
  }

  private func aboutTail() -> (report: NSView, legal: NSView, meta: NSView) {
    let support = aboutLink("Support (jrm90@me.com)", "mailto:jrm90@me.com")
    let acknowledgements = aboutLink("Acknowledgements", "https://warmth.jrmolina.workers.dev/acknowledgements")
    let privacy = aboutLink("Privacy Policy", "https://warmth.jrmolina.workers.dev/privacy")
    let terms = aboutLink("Terms of Service", "https://warmth.jrmolina.workers.dev/terms")
    let words = NSStackView(views: [support, acknowledgements, privacy, terms])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    let report = push("Report an Issue…", #selector(openLink(_:)), "Report an Issue")
    buttonLinks[ObjectIdentifier(report)] = "https://github.com/freechie/warmth/issues"
    let legal = NSStackView(views: [
      aboutFinePrint("Copyright 2026 John Richard Molina."),
      aboutFinePrint("Licensed under the Apache License 2.0."),
      aboutFinePrint("Warmth is a trademark of John Richard Molina."),
    ])
    legal.orientation = .vertical
    legal.alignment = .leading
    legal.spacing = 2
    for case let line as NSTextField in legal.arrangedSubviews {
      line.alignment = .left
    }
    return (report, legal, words)
  }

  private func aboutPage() -> NSView {
    let body = scroll(sections: licenseSections())
    let footer = updateFooter()
    let page = NSView()
    body.translatesAutoresizingMaskIntoConstraints = false
    footer.translatesAutoresizingMaskIntoConstraints = false
    page.addSubview(body)
    page.addSubview(footer)
    NSLayoutConstraint.activate([
      body.topAnchor.constraint(equalTo: page.topAnchor),
      body.leadingAnchor.constraint(equalTo: page.leadingAnchor),
      body.trailingAnchor.constraint(equalTo: page.trailingAnchor),
      body.bottomAnchor.constraint(equalTo: footer.topAnchor),
      footer.leadingAnchor.constraint(equalTo: page.leadingAnchor),
      footer.trailingAnchor.constraint(equalTo: page.trailingAnchor),
      footer.bottomAnchor.constraint(equalTo: page.bottomAnchor),
    ])
    return page
  }

  private func updateFooter() -> NSView {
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

  private func checkForUpdates(manual: Bool) {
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

  private func aboutLink(_ title: String, _ url: String) -> NSButton {
    let button = NSButton(title: title, target: self, action: #selector(openLink(_:)))
    buttonLinks[ObjectIdentifier(button)] = url
    button.isBordered = false
    button.attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .foregroundColor: NSColor.linkColor,
        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
      ]
    )
    button.alignment = .left
    button.setAccessibilityLabel(title)
    return button
  }

  private func aboutFinePrint(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    label.textColor = .secondaryLabelColor
    label.alignment = .center
    label.preferredMaxLayoutWidth = 420
    return label
  }

  private func scroll(sections: [NSView]) -> NSView {
    let stack = NSStackView(views: sections)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 20
    stack.edgeInsets = NSEdgeInsets(top: 14, left: 20, bottom: 20, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let document = SettingsFlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      stack.topAnchor.constraint(equalTo: document.topAnchor),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
      stack.widthAnchor.constraint(equalTo: document.widthAnchor),
    ])
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.automaticallyAdjustsContentInsets = false
    scroll.documentView = document
    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
      document.topAnchor.constraint(equalTo: clip.topAnchor),
    ])
    return scroll
  }

  private func section(_ title: String?, accessory: NSView? = nil, rows: [NSView], footer: String? = nil, width: CGFloat = SettingsController.cardWidth) -> NSView {
    var parts: [NSView] = []
    var header: NSView?
    if let title {
      let label = NSTextField(labelWithString: title)
      label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
      label.lineBreakMode = .byTruncatingTail
      var headParts: [NSView] = [label]
      if let accessory {
        headParts.append(accessory)
      }
      let head = NSStackView(views: headParts)
      head.orientation = .horizontal
      head.alignment = .centerY
      head.spacing = 6
      parts.append(head)
      header = head
    }
    parts.append(group(rows, width: width))
    if let footer {
      let foot = NSTextField(wrappingLabelWithString: footer)
      foot.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
      foot.textColor = .secondaryLabelColor
      foot.preferredMaxLayoutWidth = width
      let footBox = NSStackView(views: [foot])
      parts.append(footBox)
    }
    let stack = NSStackView(views: parts)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    if let header {
      stack.setCustomSpacing(8, after: header)
    }
    return stack
  }

  private func group(_ rows: [NSView], width: CGFloat = SettingsController.cardWidth) -> NSView {
    var parts: [NSView] = []
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for row in rows {
      if !parts.isEmpty {
        let line = MenuHairline(frame: .zero)
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: width - 20).isActive = true
        line.heightAnchor.constraint(equalToConstant: 1 / max(scale, 1)).isActive = true
        parts.append(line)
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
      box.widthAnchor.constraint(equalToConstant: width),
    ])
    return box
  }

  private func row(_ title: String, caption: String?, control: NSView?, below: Bool = false, verticalPadding: CGFloat = 10, width: CGFloat = 480) -> NSView {
    let captionField = SettingsFormCaption(wrappingLabelWithString: caption ?? "")
    captionField.isHidden = caption == nil
    return row(title, captionView: captionField, control: control, below: below, verticalPadding: verticalPadding, width: width)
  }

  private func row(_ title: String, captionView: NSTextField, control: NSView?, below: Bool = false, verticalPadding: CGFloat = 10, width: CGFloat = 480) -> NSView {
    let name = NSTextField(labelWithString: title)
    name.font = .systemFont(ofSize: NSFont.systemFontSize)
    name.lineBreakMode = .byTruncatingTail
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    captionView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    captionView.textColor = .secondaryLabelColor
    captionView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    var texts: [NSView] = [name]
    if !captionView.isHidden || captionView.stringValue.isEmpty == false || captionView === maxCaption || captionView === fullCaption {
      texts.append(captionView)
    }
    let words = NSStackView(views: texts)
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    if texts.contains(captionView) {
      captionView.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true
    }
    let controlWidth = below || control == nil ? 0 : (control?.fittingSize.width ?? 0) + 12
    captionView.preferredMaxLayoutWidth = width - 20 - controlWidth
    if below {
      words.widthAnchor.constraint(equalToConstant: width - 20).isActive = true
    }
    var parts: [NSView] = [words]
    if let control {
      hug(control)
      if control.accessibilityLabel() == nil || control.accessibilityLabel()?.isEmpty == true {
        control.setAccessibilityLabel(title)
      }
      parts.append(control)
    }
    let line = NSStackView(views: parts)
    line.orientation = below ? .vertical : .horizontal
    line.alignment = below ? .leading : .centerY
    line.spacing = below ? 8 : 12
    if !below {
      line.distribution = .fill
      line.setHuggingPriority(.defaultLow, for: .horizontal)
    }
    if below, let control {
      control.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true
    }
    line.edgeInsets = NSEdgeInsets(top: verticalPadding, left: 10, bottom: verticalPadding, right: 10)
    line.translatesAutoresizingMaskIntoConstraints = false
    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      line.topAnchor.constraint(equalTo: row.topAnchor),
      line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: width),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    return row
  }

  private func hug(_ view: NSView) {
    if view is TintChooser { return }
    if let stack = view as? NSStackView {
      let across = stack.orientation == .vertical
      let priority: NSLayoutConstraint.Priority = across ? .init(NSLayoutConstraint.Priority.defaultHigh.rawValue - 1) : .required
      stack.setHuggingPriority(priority, for: .horizontal)
      for part in stack.arrangedSubviews {
        hug(part)
      }
    } else {
      view.setContentHuggingPriority(.required, for: .horizontal)
      view.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
  }

  private func settingsTile(size: CGFloat) -> NSImage {
    let colors = [
      NSColor(srgbRed: 0.16, green: 0.17, blue: 0.42, alpha: 1),
      NSColor(srgbRed: 0.49, green: 0.25, blue: 0.53, alpha: 1),
      NSColor(srgbRed: 1.00, green: 0.62, blue: 0.34, alpha: 1),
    ]
    return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
      let tileRect = rect.insetBy(dx: rect.width * 0.1, dy: rect.width * 0.1)
      let tile = NSBezierPath(roundedRect: tileRect, xRadius: tileRect.width * 0.225, yRadius: tileRect.width * 0.225)
      NSGradient(colors: colors)?.draw(in: tile, angle: -90)
      let config = NSImage.SymbolConfiguration(pointSize: tileRect.width * 0.36, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
      if let symbol = NSImage(systemSymbolName: "sun.horizon", accessibilityDescription: "Warmth")?.withSymbolConfiguration(config) {
        let target = NSRect(
          x: tileRect.midX - symbol.size.width / 2,
          y: tileRect.midY - symbol.size.height / 2,
          width: symbol.size.width,
          height: symbol.size.height
        )
        symbol.draw(in: target)
      }
      return true
    }
  }

  private func installSettingsMenu() {
    if NSApp.mainMenu != nil { return }
    let bar = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu(title: "Warmth")
    appMenu.addItem(withTitle: "Close Warmth Settings", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Quit Warmth", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    bar.addItem(appItem)

    let editItem = NSMenuItem()
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    bar.addItem(editItem)

    let windowItem = NSMenuItem()
    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowItem.submenu = windowMenu
    bar.addItem(windowItem)
    NSApp.windowsMenu = windowMenu
    NSApp.mainMenu = bar
  }

  private func push(_ title: String, _ action: Selector, _ label: String) -> NSButton {
    let button = NSButton(title: title, target: self, action: action)
    button.bezelStyle = .rounded
    button.setAccessibilityLabel(label)
    return button
  }

  private func modeTitle(_ mode: ScheduleMode) -> String {
    switch mode {
    case .off: "Off"
    case .custom: "Custom"
    case .sunsetToSunrise: "Sunset to Sunrise"
    }
  }

  private func loginOn() -> Bool {
    SMAppService.mainApp.status == .enabled
  }

  @discardableResult
  private func openAllowed(_ text: String) -> Bool {
    guard let url = rampWorkspaceURL(text) as URL? else { return false }
    return NSWorkspace.shared.open(url)
  }

  private static let licenseDayParser: DateFormatter = {
    let parse = DateFormatter()
    parse.locale = Locale(identifier: "en_US_POSIX")
    parse.timeZone = TimeZone(secondsFromGMT: 0)
    parse.dateFormat = "yyyy-MM-dd"
    return parse
  }()

  private static let licenseDayDisplay: DateFormatter = {
    let show = DateFormatter()
    show.timeZone = TimeZone(secondsFromGMT: 0)
    show.dateStyle = .medium
    show.timeStyle = .none
    return show
  }()

  private func licenseDay(_ until: String) -> String {
    guard let date = Self.licenseDayParser.date(from: until) else { return until }
    return Self.licenseDayDisplay.string(from: date)
  }
}
