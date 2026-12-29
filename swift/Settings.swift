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
import os
import ServiceManagement

let settingsLog = Logger(subsystem: WarmthConstants.bundleID, category: "settings")

@MainActor
final class SettingsController: NSObject, NSWindowDelegate, NSToolbarDelegate {
  var window: NSWindow?
  var facade: MenuFacade?
  private var onIntent: ((MenuIntent) -> Void)?
  var onRefresh: (() -> Void)?
  var onShowWelcome: (() -> Void)?
  var onCLIChanged: (() -> Void)?
  var onTelemetryOptInChanged: ((Bool) -> Void)?
  private var page: SettingsPage = .settings
  private let pages = NSView()
  private var pageViews: [SettingsPage: NSView] = [:]

  private let loginSwitch = NSSwitch()
  private let warmthSwitch = NSSwitch()
  private let cycleSwitch = NSSwitch()
  let telemetrySwitch = NSSwitch()
  private let tintChooser = TintChooser()
  private let schedulePopup = NSPopUpButton()
  private let hoursLabel = NSTextField(labelWithString: "—")
  private let maxSlider = ReleaseSlider(value: Double(WarmthConstants.sliderMidpoint), minValue: 1, maxValue: 100, target: nil, action: nil)
  private let maxValue = NSTextField(labelWithString: "—")
  let maxCaption = SettingsFormCaption(wrappingLabelWithString: "")
  private let fullPicker = NSDatePicker()
  let fullCaption = SettingsFormCaption(wrappingLabelWithString: "")
  private let sunsetOffsetPopup = NSPopUpButton()
  private let weekendFullSwitch = NSSwitch()
  private let weekendFullPicker = NSDatePicker()
  private let unlockButton = NSButton(title: "Unlock…", target: nil, action: nil)
  var shortcutButtons: [NSButton] = []
  var shortcutNotes: [NSTextField] = []
  var shortcutDots: [SettingsDot] = []
  let licenseStatus = NSTextField(labelWithString: "Not active")
  var licenseDot: SettingsDot?
  var licensePitch: NSTextField?
  let buyButton = NSButton(title: "Buy", target: nil, action: nil)
  var licenseCheckout: NSTextField?
  let redeemField = NSTextField()
  let redeemButton = NSButton(title: "Activate", target: nil, action: nil)
  var redeemRow: NSView?
  var redeemGeneration = 0
  let addMacButton = NSButton(title: "Add a Mac", target: nil, action: nil)
  let seatCode = NSTextField(labelWithString: "")
  var addSection: NSView?
  // Same width as the Settings cards, centered on both pages.
  static let cardWidth: CGFloat = 480
  var cardWidth: CGFloat { Self.cardWidth }
  let updateAuto = NSButton(checkboxWithTitle: "Automatically Check For Updates", target: nil, action: nil)
  let updateLast = NSTextField(labelWithString: "Last check: Never")
  let updateStatus = NSTextField(labelWithString: "Not checked yet.")
  var updateDownload: NSButton?
  var updateInstallButton: NSButton?
  var updateCheckButton: NSButton?
  var updateChecking = false
  var updateStanding: UpdateLine = .notCheckedYet
  var availableRelease: ReleaseInfo?
  var updateInstallTask: Task<Void, Never>?
  var variantPopover: NSPopover?
  var telemetryPopover: NSPopover?
  var recordingIndex: Int?
  var recordNote: String?
  nonisolated(unsafe) var keyMonitor: Any?

  deinit {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
    }
  }
  // Checkout in flight. Refresh keeps "Waiting for checkout…" while unlicensed.
  var licenseHeld: LicenseLine?
  var licenseNotice: LicenseLine?
  var licenseNoticeExpiresAt: Date?
  var seatNotice: LicenseLine?
  var seatNoticeExpiresAt: Date?
  private var pendingTint: BarTint?
  private var tintSaveWork: DispatchWorkItem?
  var isVisible: Bool { window?.isVisible == true }
  var checkoutPollGeneration = 0
  var addMacGeneration = 0
  var buttonLinks: [ObjectIdentifier: String] = [:]
  var copyDiagnosticsButton: NSButton?
  var copyDiagnosticsResetWork: DispatchWorkItem?
  let cliStatusCaption = SettingsFormCaption(wrappingLabelWithString: "")
  let cliInstallButton = NSButton(title: "Install", target: nil, action: nil)
  var cliPathHintBox: NSView?
  var cliCommandButtons: [ObjectIdentifier: String] = [:]
  var cliCopyResetWork: [ObjectIdentifier: DispatchWorkItem] = [:]
  var checkoutInitialUntil: String?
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
    hoursLabel.stringValue = scheduleHoursText(snapshot.schedule, hours: snapshot.customHours, sunWindow: snapshot.sunWindow)

    let paid = snapshot.rampLicensed
    maxSlider.isEnabled = paid
    maxCaption.stringValue = paid ? "Warmest the ramp gets." : "Warmth Pro."
    if snapshot.maxPercent >= 1 {
      if maxSlider.integerValue != snapshot.maxPercent {
        maxSlider.integerValue = snapshot.maxPercent
      }
      maxValue.stringValue = "\(snapshot.maxPercent)%"
      maxSlider.setAccessibilityValueDescription("\(snapshot.maxPercent)%")
    } else {
      maxValue.stringValue = "—"
      maxSlider.setAccessibilityValueDescription("Not set")
    }
    unlockButton.isHidden = paid
    rampProBadge.isHidden = paid
    let hasSchedule = snapshot.schedule == .custom || snapshot.schedule == .sunsetToSunrise
    fullPicker.isEnabled = paid && hasSchedule
    if !paid {
      fullCaption.stringValue = "Warmth Pro."
    } else if !hasSchedule {
      fullCaption.stringValue = "Needs a Custom or Sunset schedule."
    } else if snapshot.schedule == .sunsetToSunrise, let offset = snapshot.sunsetOffsetMinutes {
      let hours = offset / 60
      fullCaption.stringValue = "Using +\(hours)h after sunset."
    } else {
      fullCaption.stringValue = "When warmth reaches Max."
    }
    let shownMinute = snapshot.fullAtMinute ?? minute(of: Date())
    fullPicker.locale = WarmthConstants.clockLocale(is24Hour: hourCycleIs24())
    if pickerMinute(of: fullPicker.dateValue) != shownMinute, let date = pickerDate(minute: shownMinute) {
      fullPicker.dateValue = date
    }

    sunsetOffsetPopup.isEnabled = paid
    let selectedOffsetTag = snapshot.sunsetOffsetMinutes ?? 0
    if let item = sunsetOffsetPopup.menu?.item(withTag: selectedOffsetTag) {
      sunsetOffsetPopup.select(item)
    }

    weekendFullSwitch.isEnabled = paid
    let weekendActive = snapshot.weekendFullAtMinute != nil
    weekendFullSwitch.state = weekendActive ? .on : .off
    weekendFullPicker.isEnabled = paid && weekendActive
    weekendFullPicker.locale = WarmthConstants.clockLocale(is24Hour: hourCycleIs24())
    let weekendMinute = snapshot.weekendFullAtMinute ?? snapshot.fullAtMinute ?? 23 * 60
    if pickerMinute(of: weekendFullPicker.dateValue) != weekendMinute, let date = pickerDate(minute: weekendMinute) {
      weekendFullPicker.dateValue = date
    }
    showLicense()
    showShortcuts()
    showCLIStatus()
    showTelemetrySetting()
  }

  func windowWillClose(_ notification: Notification) {
    flushPendingTint()
    copyDiagnosticsResetWork?.cancel()
    copyDiagnosticsResetWork = nil
    copyDiagnosticsButton?.title = "Copy Diagnostics"
    resetCLICopyButtons()
    if let task = updateInstallTask {
      task.cancel()
      updateInstallTask = nil
      updateCheckButton?.isEnabled = true
      updateInstallButton?.title = "Update Now"
      applyUpdateLine(updateStanding)
    }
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
    telemetryPopover?.close()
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
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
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
    window.titlebarSeparatorStyle = .automatic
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
    let sliderWidth = max(80, floor(480 - 28 - less.fittingSize.width - more.fittingSize.width - 40 - 24))
    maxSlider.widthAnchor.constraint(equalToConstant: sliderWidth).isActive = true
    let maxLine = NSStackView(views: [less, maxSlider, more, maxValue])
    maxLine.orientation = .horizontal
    maxLine.alignment = .centerY
    maxLine.spacing = 8
    pageViews[.settings] = scroll(sections: [
      section("Startup", rows: [
        row("Open at login", caption: "Starts when you log in.", control: loginSwitch),
        row("Welcome guide", caption: "Quick tour of the menu bar and CLI.", control: push("Show…", #selector(showWelcomeGuide(_:)), "Show welcome guide")),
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
        row("Sunset target", caption: "Optional offset when Schedule is Sunset to Sunrise.", control: sunsetOffsetPopup),
        row("Weekend Full at", caption: "Optional separate Full at time on Saturday & Sunday.", control: weekendFullControl()),
      ], footer: "Glides to Max throughout the evening on Custom or Sunset to Sunrise schedules."),
      keyboardSection(),
      cliSection(),
      privacySection(),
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
    schedulePopup.isBordered = false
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
    for (title, minutes) in [
      ("Use Full at time", 0),
      ("1 hour after sunset", 60),
      ("2 hours after sunset", 120),
      ("3 hours after sunset", 180),
      ("4 hours after sunset", 240),
    ] {
      sunsetOffsetPopup.addItem(withTitle: title)
      sunsetOffsetPopup.lastItem?.tag = minutes
    }
    sunsetOffsetPopup.isBordered = false
    sunsetOffsetPopup.target = self
    sunsetOffsetPopup.action = #selector(sunsetOffsetChanged(_:))
    weekendFullSwitch.target = self
    weekendFullSwitch.action = #selector(weekendSwitchChanged(_:))
    weekendFullPicker.datePickerStyle = .textFieldAndStepper
    weekendFullPicker.datePickerElements = .hourMinute
    weekendFullPicker.datePickerMode = .single
    weekendFullPicker.isBezeled = true
    weekendFullPicker.calendar = calendar
    weekendFullPicker.timeZone = calendar.timeZone
    weekendFullPicker.dateValue = pickerDate(minute: 23 * 60) ?? pickerReferenceDay
    weekendFullPicker.target = self
    weekendFullPicker.action = #selector(weekendFullAtChanged(_:))
    weekendFullPicker.setAccessibilityLabel("Weekend Full at")
    unlockButton.target = self
    unlockButton.action = #selector(showLicensePage(_:))
    unlockButton.bezelStyle = .rounded
    unlockButton.setContentHuggingPriority(.required, for: .horizontal)
    unlockButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    buyButton.target = self
    buyButton.action = #selector(buy(_:))
    buyButton.bezelStyle = .rounded
    buyButton.bezelColor = .controlAccentColor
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
    maxSlider.setAccessibilityValueDescription("\(value)%")
    guard sender.shouldCommit else { return }
    onIntent?(.setMax(value))
  }

  @objc private func fullAtChanged(_ sender: NSDatePicker) {
    guard !refreshing else { return }
    onIntent?(.setFullAt(pickerMinute(of: sender.dateValue)))
  }

  @objc private func sunsetOffsetChanged(_ sender: NSPopUpButton) {
    guard !refreshing else { return }
    let minutes = sender.selectedTag()
    onIntent?(.setSunsetOffset(minutes > 0 ? minutes : nil))
  }

  @objc private func weekendSwitchChanged(_ sender: NSSwitch) {
    guard !refreshing else { return }
    if sender.state == .on {
      onIntent?(.setWeekendFullAt(pickerMinute(of: weekendFullPicker.dateValue)))
    } else {
      onIntent?(.setWeekendFullAt(nil))
    }
  }

  @objc private func weekendFullAtChanged(_ sender: NSDatePicker) {
    guard !refreshing, weekendFullSwitch.state == .on else { return }
    onIntent?(.setWeekendFullAt(pickerMinute(of: sender.dateValue)))
  }

  private func weekendFullControl() -> NSView {
    let line = NSStackView(views: [weekendFullPicker, weekendFullSwitch])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = 10
    return line
  }

  @objc private func showLicensePage(_ sender: NSButton) {
    show(page: .about)
  }

  @objc private func showWelcomeGuide(_ sender: NSButton) {
    onShowWelcome?()
  }

  @objc private func openNotifications(_ sender: NSButton) {
    openAllowed("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
  }

  @objc private func openNightShift(_ sender: NSButton) {
    openAllowed("x-apple.systempreferences:com.apple.Displays-Settings.extension?nightShift")
  }

  @objc func openLink(_ sender: NSButton) {
    guard let link = buttonLinks[ObjectIdentifier(sender)] else { return }
    openAllowed(link)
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
  func openAllowed(_ text: String) -> Bool {
    guard let url = rampWorkspaceURL(text) as URL? else { return false }
    return NSWorkspace.shared.open(url)
  }
}
