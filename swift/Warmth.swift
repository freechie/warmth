import Foundation

enum WarmthConstants {
  static let bundleID = "io.github.freechie.warmth"
  static let welcomeShownKey = "\(bundleID).welcomeShown"
  static let telemetryOptInKey = "\(bundleID).telemetryOptIn"
  static let telemetryLastSentKey = "\(bundleID).telemetryLastSentAt"
  static let noReleasePublishedNotice = "No release published."
  static let updateCheckFailedNotice = "Couldn't check for updates."
  static let upToDateNotice = "You're up to date."
  static let sliderMidpoint = 50
  static let minutesPerDay = 1440
  static let menuBarTitleSeconds: TimeInterval = 3
  static let licenseQueue = DispatchQueue(label: "\(bundleID).license", qos: .utility)

  static func clockLocale(is24Hour: Bool) -> Locale {
    Locale(identifier: is24Hour ? "en_GB" : "en_US_POSIX")
  }
}

struct Warmth: Equatable {
  let percent: Int

  init?(_ percent: Int) {
    guard (0...100).contains(percent) else { return nil }
    self.percent = percent
  }
}

enum WarmthReading: Equatable {
  case on(Warmth)
  case off
  case unreadable
  case unavailable
}

func menuTitle(for reading: WarmthReading) -> String {
  switch reading {
  case .on(let warmth): "\(warmth.percent)%"
  case .off: "Off"
  case .unreadable: "Unavailable"
  case .unavailable: "Night Shift is unavailable"
  }
}

func reading(strength: Int?, enabled: Bool?) -> WarmthReading {
  guard let strength, let warmth = Warmth(strength), let enabled else { return .unreadable }
  guard enabled else { return .off }
  return .on(warmth)
}

// Where readings come from: WarmthClient in the app, a fake in the tests.
// Committing warmth goes through RampEngine.applyWarmth, never here.
@MainActor
protocol WarmthSource {
  func read() -> WarmthReading
  // Live drag: set strength only, no readback. Release goes through the ramp.
  func stage(_ warmth: Warmth)
}

// The slider for a reading. A nil value leaves the slider where it is.
struct SliderState: Equatable {
  let isEnabled: Bool
  let value: Int?
}

func sliderState(for reading: WarmthReading) -> SliderState {
  switch reading {
  case .on(let warmth): SliderState(isEnabled: true, value: warmth.percent)
  case .off: SliderState(isEnabled: true, value: 0)
  case .unreadable, .unavailable: SliderState(isEnabled: false, value: nil)
  }
}
