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
  func aboutPage() -> NSView {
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
      Set your screen warmth from the menu bar or CLI instead of digging through System Settings. \
      Choose a maximum warmth and let your display ramp up gradually to peak intensity right on time. \
      The evening ramp and intensity maximums are available in Warmth Pro.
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
    let adding = section("Other Macs", rows: [add], footer: "One purchase covers 2 Macs.", width: cardWidth)
    addSection = adding
    adding.setContentHuggingPriority(.required, for: .horizontal)
    adding.setContentCompressionResistancePriority(.required, for: .horizontal)
    adding.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
    return [
      top,
      adding,
    ]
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
    let copyDiag = push("Copy Diagnostics", #selector(copyDiagnostics(_:)), "Copy Diagnostics")
    copyDiagnosticsButton = copyDiag
    let actions = NSStackView(views: [report, copyDiag])
    actions.orientation = .horizontal
    actions.alignment = .centerY
    actions.spacing = 8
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
    return (actions, legal, words)
  }

  @objc private func copyDiagnostics(_ sender: NSButton) {
    let licenseText: String
    if rampPaidLicensed() {
      let until = rampLicenseUntil() as String?
      if until == "9999-12-31" {
        licenseText = "paid (lifetime)"
      } else {
        licenseText = "paid (until \(until ?? "unknown"))"
      }
    } else if rampTrialActive() {
      licenseText = "trial (\(rampTrialDaysLeft()) days left)"
    } else {
      licenseText = "unlicensed"
    }
    let input = DiagnosticsInput(
      appVersion: appVersionText(),
      osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      arch: "arm64",
      installID: rampExistingInstallID() as String?,
      licenseStatus: licenseText,
      serverOrigin: rampServerOrigin() as String?,
      snapshot: facade?.snapshot() ?? .unavailable,
      frameworks: warmthFrameworkDiagnostics() as String
    )
    let report = formatDiagnosticsReport(input)
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(report, forType: .string)

    copyDiagnosticsResetWork?.cancel()
    sender.title = "Copied"
    let work = DispatchWorkItem { [weak self] in
      self?.copyDiagnosticsButton?.title = "Copy Diagnostics"
      self?.copyDiagnosticsResetWork = nil
    }
    copyDiagnosticsResetWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
  }

  @objc func buy(_ sender: NSButton) {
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

  func showLicense() {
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

  @objc func redeemCode(_ sender: Any?) {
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

  @objc func addMac(_ sender: NSButton) {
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
