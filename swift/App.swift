import AppKit
import CWarmth
import os
import ServiceManagement
import UserNotifications

private let appLog = Logger(subsystem: WarmthConstants.bundleID, category: "app")

@MainActor
final class RampNotifier: NSObject, UNUserNotificationCenterDelegate {
  static let shared = RampNotifier()

  func installDelegate() {
    guard Bundle.main.bundleIdentifier != nil else { return }
    UNUserNotificationCenter.current().delegate = self
  }

  func post(_ notice: RampNotice) {
    appLog.info("ramp notice \(String(describing: notice), privacy: .public)")
    guard Bundle.main.bundleIdentifier != nil else { return }
    let formatted = rampNoticeMessage(notice)
    let identifier = formatted.identifier
    let title = formatted.title
    let body = formatted.body
    Task.detached {
      let center = UNUserNotificationCenter.current()
      let status = await center.notificationSettings().authorizationStatus
      if status == .notDetermined {
        let granted: Bool
        do {
          granted = try await center.requestAuthorization(options: [.alert])
        } catch {
          appLog.error("notification authorization failed: \(error.localizedDescription, privacy: .public)")
          return
        }
        guard granted else { return }
      } else if status != .authorized && status != .provisional {
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      let request = UNNotificationRequest(
        identifier: identifier,
        content: content,
        trigger: nil
      )
      do {
        try await center.add(request)
      } catch {
        appLog.error("notification delivery failed: \(error.localizedDescription, privacy: .public)")
      }
    }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let menuFacade: MenuFacade?
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var panel: MenuPanel?
  private var rampTimer: Timer?
  private var licenseTimer: Timer?
  private var licenseRefreshing = false
  private var telemetryInFlight = false
  private var telemetryLastAttemptAt: Date?
  private var barTitleTimer: Timer?
  private var barTitleText = ""
  private var barTitleVisible = false
  private var menuOpen = false
  private var cachedBarImage: NSImage?
  private var cachedBarTint: BarTint?
  // True while Color temp is mid-drag (stageWarmth). Blocks hotkey holds.
  private var warmthDragging = false
  private let settings = SettingsController()
  private let welcome = WelcomeController()
  private let menuBarPointer = MenuBarPointer()
  private let commands = CommandListener()

  init(menu: MenuFacade?) {
    menuFacade = menu
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    statusItem.autosaveName = "warmth"
    statusItem.button?.toolTip = "Warmth"
    RampNotifier.shared.installDelegate()
    readHourCycle()
    _ = rampStartTrialIfNeeded()
    startCommandListener()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(systemColorsChanged(_:)),
      name: NSColor.systemColorsDidChangeNotification,
      object: nil
    )
    let distributed = DistributedNotificationCenter.default()
    distributed.addObserver(
      self,
      selector: #selector(systemColorsChanged(_:)),
      name: Notification.Name("AppleColorPreferencesChangedNotification"),
      object: nil
    )
    distributed.addObserver(
      self,
      selector: #selector(systemColorsChanged(_:)),
      name: Notification.Name("AppleInterfaceThemeChangedNotification"),
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(clockOrWakeChanged(_:)),
      name: NSNotification.Name.NSSystemClockDidChange,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(clockOrWakeChanged(_:)),
      name: NSNotification.Name.NSSystemTimeZoneDidChange,
      object: nil
    )
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(clockOrWakeChanged(_:)),
      name: NSWorkspace.didWakeNotification,
      object: nil
    )
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(clockOrWakeChanged(_:)),
      name: NSWorkspace.screensDidWakeNotification,
      object: nil
    )
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(systemColorsChanged(_:)),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(systemColorsChanged(_:)),
      name: NSApplication.didChangeScreenParametersNotification,
      object: nil
    )

    let panel = MenuPanel()
    panel.onIntent = { [weak self] intent in
      self?.perform(intent)
    }
    self.panel = panel

    let menu = NSMenu()
    // Items with no action stay enabled, so the sliders get drags (d:4561).
    menu.autoenablesItems = false
    menu.delegate = self
    let content = NSMenuItem()
    content.view = panel
    menu.addItem(content)
    menu.addItem(.separator())
    let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: "")
    settingsItem.target = self
    menu.addItem(settingsItem)
    menu.addItem(
      NSMenuItem(
        title: "Quit Warmth",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
    )
    settings.onRefresh = { [weak self] in
      guard let self else { return }
      self.show(self.menuFacade?.snapshot() ?? .unavailable)
    }
    settings.onShowWelcome = { [weak self] in
      self?.welcome.show()
    }
    settings.onCLIChanged = { [weak self] in
      self?.welcome.refreshCLIStatus()
    }
    settings.onTelemetryOptInChanged = { [weak self] enabled in
      if enabled {
        self?.maybeSendTelemetry()
      }
    }
    welcome.isSettingsVisible = { [weak self] in
      self?.settings.isVisible == true
    }
    welcome.onOpenSettings = { [weak self] in
      self?.showSettings(nil)
    }
    welcome.onGetStarted = { [weak self] in
      guard let self, let button = self.statusItem.button else { return }
      self.barTitleTimer?.invalidate()
      self.barTitleTimer = nil
      self.barTitleVisible = false
      self.clearBarTitle(on: button)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
        guard let self, let button = self.statusItem.button else { return }
        self.menuBarPointer.show(relativeTo: button)
      }
    }
    welcome.onCLIChanged = { [weak self] in
      guard let self, self.settings.isVisible else { return }
      self.settings.showCLIStatus()
    }
    statusItem.menu = menu
    if let menuFacade {
      menuFacade.showWarmthInBar = menuBarWarmthShown()
    }
    show(menuFacade?.snapshot() ?? .unavailable)
    wireHotKeys()
    WarmthHotKeys.shared.start()
    startRampTimer()
    startLicenseRefreshTimer()
    welcome.showIfFirstRun()
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
      self?.maybeSendTelemetry()
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    NotificationCenter.default.removeObserver(self)
    DistributedNotificationCenter.default().removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    rampTimer?.invalidate()
    barTitleTimer?.invalidate()
    licenseTimer?.invalidate()
    menuBarPointer.close()
    commands.stop()
    WarmthHotKeys.shared.stop()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      settings.deminiaturizeIfOpen()
    }
    return true
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    var tokens: [String] = []
    var codes: [String] = []
    for url in urls {
      guard let scheme = url.scheme?.lowercased(),
        scheme == "warmth",
        url.host?.lowercased() == "license",
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
      else { continue }
      if let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty {
        tokens.append(token)
      }
      if let code = items.first(where: { $0.name == "code" })?.value?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        rampSeatCodeWellFormed(code)
      {
        codes.append(code)
      }
    }
    guard !tokens.isEmpty || !codes.isEmpty else { return }
    let tokensToInstall = tokens
    let codesToRedeem = codes
    WarmthConstants.licenseQueue.async { [weak self] in
      var installed = false
      for token in tokensToInstall {
        var stderrLine: NSString?
        if rampInstallReported(token, nil, &stderrLine) == 0 {
          installed = true
        } else {
          let reason = (stderrLine as String?) ?? "unknown error"
          appLog.error("URL license install failed: \(reason, privacy: .public)")
        }
      }
      for code in codesToRedeem {
        var stderrLine: NSString?
        if rampRedeemSeatCode(code, nil, &stderrLine) == 0 {
          installed = true
        } else {
          let reason = (stderrLine as String?) ?? "unknown error"
          appLog.error("URL activation code failed: \(reason, privacy: .public)")
        }
      }
      if installed {
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            guard let self else { return }
            let snap = self.menuFacade?.snapshot() ?? .unavailable
            self.show(snap)
            self.settings.refresh(snap)
          }
        }
      }
    }
  }

  // After max/full are loaded into RampEngine, before the first tick owns the
  // evening. A held lock leaves the menu running; the CLI keeps the other process.
  private func startCommandListener() {
    _ = commands.start { [weak self] line in
      self?.handleCommand(line) ?? "failed"
    }
  }

  private func handleCommand(_ line: String) -> String {
    guard let menuFacade else { return "failed" }
    let reply = menuFacade.reply(
      to: line,
      loginOn: { SMAppService.mainApp.status == .enabled },
      setLogin: { on in
        let service = SMAppService.mainApp
        do {
          if on { try service.register() } else { try service.unregister() }
        } catch {
          appLog.error("SMAppService \(on ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        if service.status == .requiresApproval { return "approval" }
        if (service.status == .enabled) != on { return "failed" }
        return on ? "on" : "off"
      }
    )
    let mutates = line != "status" && line != "schedule" && line != "clock" && line != "login" && line != "dark" && line != "tone"
    if mutates {
      show(menuFacade.snapshot())
    }
    return reply
  }

  // 60s wall clock, fires once at launch (matches ObjC dispatch_walltime(NULL,0)).
  // .default mode: does not tick while the menu is tracking (avoids mid-drag retarget).
  private func startRampTimer() {
    let timer = Timer(
      timeInterval: 60,
      target: self,
      selector: #selector(rampTickTimerFired(_:)),
      userInfo: nil,
      repeats: true
    )
    RunLoop.main.add(timer, forMode: .default)
    rampTimer = timer
    timer.fire()
  }

  private func startLicenseRefreshTimer() {
    let timer = Timer(
      timeInterval: 3600,
      target: self,
      selector: #selector(licenseRefreshTimerFired(_:)),
      userInfo: nil,
      repeats: true
    )
    RunLoop.main.add(timer, forMode: .default)
    licenseTimer = timer
    refreshLicenseIfNeeded()
  }

  @objc private func licenseRefreshTimerFired(_ timer: Timer) {
    refreshLicenseIfNeeded()
    maybeSendTelemetry()
  }

  private func maybeSendTelemetry() {
    guard !telemetryInFlight else { return }
    let optIn = UserDefaults.standard.bool(forKey: WarmthConstants.telemetryOptInKey)
    let lastSent = UserDefaults.standard.object(forKey: WarmthConstants.telemetryLastSentKey) as? Date
    let now = Date()
    guard telemetryShouldSend(optIn: optIn, lastSent: lastSent, now: now) else { return }
    if let lastAttempt = telemetryLastAttemptAt, now.timeIntervalSince(lastAttempt) < 600 {
      return
    }
    guard let endpoint = telemetryEndpointURL(serverOrigin: rampServerOrigin() as String?) else { return }
    let rawVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    let snapshot = menuFacade?.snapshot() ?? .unavailable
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
    guard let payload = telemetryPayload(
      appVersion: rawVersion,
      osMajor: osMajor,
      schedule: snapshot.schedule,
      licenseState: licenseState,
      cliInstalled: cliInstalled,
      nightShiftOK: nightShiftOK
    ) else { return }

    telemetryInFlight = true
    telemetryLastAttemptAt = now
    Task { [weak self] in
      let sent = await TelemetryClient.send(payload, to: endpoint)
      guard let self else { return }
      self.telemetryInFlight = false
      if sent {
        UserDefaults.standard.set(Date(), forKey: WarmthConstants.telemetryLastSentKey)
      }
    }
  }

  private func refreshLicenseIfNeeded() {
    guard !licenseRefreshing, rampLicenseNeedsRefresh() else { return }
    licenseRefreshing = true
    WarmthConstants.licenseQueue.async { [weak self] in
      let updated = rampTakeLicenseUpdate(nil, nil) == 0
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self else { return }
          self.licenseRefreshing = false
          if updated {
            let snap = self.menuFacade?.snapshot() ?? .unavailable
            self.show(snap)
            self.settings.refresh(snap)
          }
        }
      }
    }
  }

  @objc private func rampTickTimerFired(_ timer: Timer) {
    rampTick()
  }

  @objc private func clockOrWakeChanged(_ notification: Notification) {
    guard !warmthDragging, !WarmthHotKeys.shared.isHolding else { return }
    menuFacade?.handleClockOrWakeChange()
    rampTick()
  }

  // The menu is closed: this timer does not fire while it is tracking.
  // Update the bar. menuWillOpen reads the menu.
  private func rampTick() {
    guard !warmthDragging, !WarmthHotKeys.shared.isHolding else { return }
    guard let menuFacade else { return }
    if menuOpen {
      show(menuFacade.snapshotAfterTick())
      return
    }
    let reading = menuFacade.warmthAfterTick()
    if settings.isVisible {
      settings.refresh(menuFacade.snapshot())
    }
    guard let button = statusItem.button else { return }
    let title = statusItemTitle(for: reading, showWarmthInBar: menuFacade.showWarmthInBar)
    applyBarTitle(title, to: button)
  }

  func menuWillOpen(_ menu: NSMenu) {
    menuBarPointer.close()
    NSApp.activate(ignoringOtherApps: true)
    menuOpen = true
    show(menuFacade?.snapshot() ?? .unavailable)
    WarmthHotKeys.shared.menuWillOpen()
  }

  func menuDidClose(_ menu: NSMenu) {
    menuOpen = false
    warmthDragging = false
    panel?.endDrag()
    WarmthHotKeys.shared.menuDidClose()
  }

  @objc private func showSettings(_ sender: Any?) {
    settings.show(facade: menuFacade) { [weak self] intent in
      self?.perform(intent)
    }
  }

  private func wireHotKeys() {
    let keys = WarmthHotKeys.shared
    keys.currentPercent = { [weak self] in
      guard let reading = self?.menuFacade?.currentWarmth() else { return nil }
      switch reading {
      case .on(let warmth): return warmth.percent
      case .off: return 0
      case .unreadable, .unavailable: return nil
      }
    }
    keys.isSliderTracking = { [weak self] in
      self?.warmthDragging == true
    }
    keys.onPreview = { [weak self] percent in
      guard let self, let warmth = Warmth(percent) else { return }
      self.menuFacade?.stageWarmth(warmth)
      if self.menuOpen {
        self.panel?.previewWarmth(percent)
      }
      if let button = self.statusItem.button {
        let shown = self.menuFacade?.showWarmthInBar ?? true
        let reading: WarmthReading = percent == 0 ? .off : .on(warmth)
        self.applyBarTitle(statusItemTitle(for: reading, showWarmthInBar: shown), to: button)
      }
    }
    keys.onCommit = { [weak self] percent in
      guard let self, let warmth = Warmth(percent) else { return }
      self.warmthDragging = false
      self.show(self.menuFacade?.apply(.setWarmth(warmth)) ?? .unavailable)
    }
  }

  private func perform(_ intent: MenuIntent) {
    guard let menuFacade else { return }
    // Live drag skips snapshot, render, and bar title; the bar updates on release.
    if case .stageWarmth(let warmth) = intent {
      warmthDragging = true
      menuFacade.stageWarmth(warmth)
      return
    }
    warmthDragging = false
    show(menuFacade.apply(intent))
  }

  private func show(_ snapshot: MenuSnapshot) {
    let appearance: NSAppearance?
    if menuFacade == nil {
      appearance = nil
    } else {
      let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
      let name: NSAppearance.Name = snapshot.darkModeOn
        ? (highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        : (highContrast ? .accessibilityHighContrastAqua : .aqua)
      appearance = NSAppearance(named: name)
    }
    statusItem.menu?.appearance = appearance
    if menuOpen {
      panel?.appearance = appearance
      panel?.render(snapshot)
    }
    settings.refresh(snapshot)
    guard let button = statusItem.button else { return }
    button.toolTip = menuHeaderTitle(rampLicensed: snapshot.rampLicensed)
    let title = statusItemTitle(for: snapshot.warmth, showWarmthInBar: snapshot.showWarmthInBar)
    applyBarTitle(title, to: button)
  }

  private func applyBarTitle(_ title: String, to button: NSStatusBarButton) {
    let tint = barTint()
    if cachedBarImage == nil || cachedBarTint != tint {
      cachedBarImage = menuBarImage(for: tint)
      cachedBarTint = tint
    }
    if let cachedBarImage {
      button.image = cachedBarImage
    }
    let previous = barTitleText
    let reveal = menuBarTitleReveal(current: title, previous: previous, visible: barTitleVisible)
    barTitleText = reveal.text
    if reveal.visible {
      let changed = reveal.text != previous || !barTitleVisible
      barTitleVisible = true
      paintBarTitle(reveal.text, on: button)
      if changed {
        armBarTitleTimer()
      }
      return
    }
    barTitleVisible = false
    barTitleTimer?.invalidate()
    barTitleTimer = nil
    clearBarTitle(on: button)
  }

  private func paintBarTitle(_ title: String, on button: NSStatusBarButton) {
    let size = NSFont.systemFontSize(for: NSControl.ControlSize.regular)
    button.attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
      ]
    )
    button.imagePosition = .imageLeading
  }

  private func clearBarTitle(on button: NSStatusBarButton) {
    button.title = button.image == nil ? "Warmth" : ""
    button.imagePosition = button.image == nil ? .imageLeading : .imageOnly
  }

  private func armBarTitleTimer() {
    barTitleTimer?.invalidate()
    let timer = Timer(
      timeInterval: WarmthConstants.menuBarTitleSeconds,
      target: self,
      selector: #selector(hideBarTitle),
      userInfo: nil,
      repeats: false
    )
    RunLoop.main.add(timer, forMode: .common)
    barTitleTimer = timer
  }

  @objc private func hideBarTitle() {
    barTitleTimer = nil
    barTitleVisible = false
    guard let button = statusItem.button else { return }
    clearBarTitle(on: button)
  }

  @objc private func systemColorsChanged(_ notification: Notification) {
    cachedBarImage = nil
    show(menuFacade?.snapshot() ?? .unavailable)
  }
}
