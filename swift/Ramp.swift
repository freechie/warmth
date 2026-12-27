import CNightshift
import os

private let log = Logger(subsystem: WarmthConstants.bundleID, category: "ramp")

/// A minute of the local day, 0..<1440.
struct Minute: Equatable, Comparable {
  let value: Int

  init?(_ value: Int) {
    guard (0..<1440).contains(value) else { return nil }
    self.value = value
  }

  fileprivate init?(_ value: Int32) { self.init(Int(value)) }

  fileprivate var c: Int32 { Int32(value) }

  static func < (a: Minute, b: Minute) -> Bool { a.value < b.value }
}

/// The Custom schedule window. The end minute is outside it.
struct ScheduleWindow: Equatable {
  let start: Minute
  let end: Minute

  func contains(_ now: Minute) -> Bool { insideWindow(start.c, end.c, now.c) }
  // Unlike contains, the end counts.
  func admits(fullAt clock: Minute) -> Bool { nsClockInSchedule(start.c, end.c, clock.c) }
  func isAhead(of now: Minute, clock: Minute) -> Bool { nsAheadOfTurnOn(now.c, start.c, clock.c) }
  func minutesUntilStart(from now: Minute) -> Int { Int(minutesBetween(now.c, start.c)) }
}

/// One Night Shift status read. `window` is nil unless mode == .custom.
struct NightShiftStatus: Equatable {
  let mode: ScheduleMode
  let window: ScheduleWindow?
  let enabled: Bool
}

/// What the ramp reads and writes outside itself: NightShiftClient in the app,
/// a fake in the tests.
@MainActor
protocol RampHardware: AnyObject {
  func nightShift() -> NightShiftStatus?
  func strength() -> Int?
  /// applyStrength: turns Night Shift on for >0. The stored value, or nil on failure.
  func write(_ warmth: Warmth) -> Int?
  /// stageStrength(1) only. The drag stage() path flushes setEnabled(true),
  /// which would turn Night Shift on before the schedule does.
  func arm() -> Bool
  func licensed() -> Bool
  func minuteNow() -> Minute?
}

/// Warmth moves from `fromValue` at `fromMinute` to max at `toMinute`.
/// `toMinute == fromMinute` holds at max.
struct Glide: Equatable {
  let fromMinute: Minute
  let fromValue: Int
  let toMinute: Minute
  /// Progress stage already announced, 0...3.
  var announced: Int = 0

  init(from fromMinute: Minute, value fromValue: Int, to toMinute: Minute) {
    self.fromMinute = fromMinute
    self.fromValue = fromValue
    self.toMinute = toMinute
  }

  func value(at now: Minute, max: Int) -> Int {
    glideWarmth(fromMinute.c, toMinute.c, fromValue, max, now.c)
  }

  func stage(at now: Minute) -> Int { Int(nsGlideStage(fromMinute.c, toMinute.c, now.c)) }
}

enum RampPhase: Equatable {
  case idle
  case gliding(Glide)
  /// Full at was set ahead of turn-on, so the glide runs before the window opens.
  case early(Glide)
  /// In the window with warmth off. The next enabled tick adopts the current
  /// strength and retargets.
  case suspended

  var glide: Glide? {
    switch self {
    case .gliding(let g), .early(let g): g
    case .idle, .suspended: nil
    }
  }
}

/// The saved max and Full at. `max` nil means no max saved yet.
struct RampSettings: Equatable {
  var max: Warmth?
  var fullAtClock: Minute?
}

/// Reset together when the schedule start changes.
private struct Tonight: Equatable {
  var scheduleStart: Minute?
  var scheduleEnd: Minute?
  /// Tonight's resolved Full at.
  var fullAt: Minute?
  /// arm() already ran for this start.
  var armedStart: Minute?
  var preArmStrength: Int?
}

/// What the ramp tells the user.
enum RampNotice: Equatable {
  case outsideSchedule
  case couldNotSaveTime
  case progress(Int, max: Int, reaching: Minute?)
}

struct RampNoticeMessage: Equatable, Sendable {
  let identifier: String
  let title: String
  let body: String
}

func rampNoticeMessage(_ notice: RampNotice) -> RampNoticeMessage {
  switch notice {
  case .outsideSchedule:
    return RampNoticeMessage(
      identifier: "warmth.ramp.error",
      title: "Warmth",
      body: "Full at must be inside your Custom Night Shift schedule."
    )
  case .couldNotSaveTime:
    return RampNoticeMessage(
      identifier: "warmth.ramp.error",
      title: "Warmth",
      body: "Couldn't save Full at time."
    )
  case .progress(let warmth, let max, let reaching):
    let body: String
    if let reaching, let at = clockString(reaching.c) {
      body = "Evening ramp at \(warmth)% — reaching \(max)% at \(at)."
    } else {
      body = "Evening ramp reached \(max)%."
    }
    return RampNoticeMessage(
      identifier: "warmth.ramp.progress",
      title: "Warmth",
      body: body
    )
  }
}

enum MaxOutcome: Equatable { case locked, invalid, saveFailed, saved, retargeted, capped }

enum FullAtOutcome: Equatable {
  case locked, invalid, needsCustomSchedule, saveFailed
  case refusedOutsideSchedule
  case early
  case saved
  case retargeted
  case heldAtMax
}

private func logNotice(_ notice: RampNotice) {
  log.info("ramp notice \(String(describing: notice), privacy: .public)")
}

/// Owns the ramp state and is the only writer of the max and full files.
@MainActor
final class RampEngine {
  static let glideMinutes = 30
  static let armMinutes = 2
  // The daemon glides toward 50 before any max is saved.
  private static let unsetMax = 50

  private(set) var phase: RampPhase = .idle
  private(set) var settings: RampSettings
  private(set) var lastTickReading: WarmthReading?
  /// The strength this engine last wrote. A different reading is a manual change.
  private var applied: Int?
  private var tonight = Tonight()
  private var loggedSchedule = false

  private let hardware: any RampHardware
  private let files: MenuFiles
  private let notify: @MainActor (RampNotice) -> Void

  init(
    hardware: any RampHardware,
    files: MenuFiles,
    notify: @escaping @MainActor (RampNotice) -> Void = logNotice
  ) {
    self.hardware = hardware
    self.files = files
    self.notify = notify
    settings = RampSettings(
      max: files.readMax().flatMap(Warmth.init),
      fullAtClock: files.readFullAt().flatMap(Minute.init)
    )
  }

  var isLicensed: Bool { hardware.licensed() }

  private var maxValue: Int { settings.max?.percent ?? Self.unsetMax }

  /// Four-field status for nightshiftd.sock. Unset max is -1.
  func statusWire() -> (now: Int, max: Int, state: String, full: Int)? {
    guard let nowStrength = hardware.strength(), let status = hardware.nightShift() else {
      return nil
    }
    let max = settings.max?.percent ?? -1
    let minute = hardware.minuteNow()
    let state = statusWireState(enabled: status.enabled, phase: status.mode == .custom ? phase : .idle, now: minute)
    let full = status.mode == .custom && status.window != nil
      ? (shownFullAt(status: status, now: minute) ?? -1)
      : -1
    return (nowStrength, max, state, full)
  }

  func minuteNow() -> Minute? { hardware.minuteNow() }

  /// The minute Full at shows. A saved time or the evening's chosen climax
  /// wins. Before the evening chooses, this is 8 hours from now, or the
  /// schedule's end when that is sooner. Nothing here is written.
  func shownFullAt() -> Int? {
    guard let now = hardware.minuteNow() else { return settings.fullAtClock?.value }
    return shownFullAt(status: hardware.nightShift(), now: now)
  }

  /// Full at from a status the caller already read. Does not read Night Shift again.
  func shownFullAt(status: NightShiftStatus?, now: Minute?) -> Int? {
    if let now, let status, status.mode == .custom, let window = status.window {
      if let chosen = tonight.fullAt { return chosen.value }
      let saved = Int32(settings.fullAtClock?.value ?? -1)
      let minute = Int(nsDefaultFullAt(window.start.c, window.end.c, saved, now.c))
      if minute >= 0 { return minute }
    }
    return settings.fullAtClock?.value
  }

  /// Socket `max`: save always; retarget when inside an enabled Custom window or active early ramp.
  /// Unlike the menu Max slider, a lower max outside the evening does not cap warmth.
  @discardableResult
  func setMaxFromCommand(_ percent: Int) -> MaxOutcome {
    guard isLicensed else { return .locked }
    guard (1...100).contains(percent) else { return .invalid }
    guard rememberMax(percent) else { return .saveFailed }
    if let scheduled = customNow(), scheduled.status.enabled {
      if scheduled.window.contains(scheduled.now) {
        syncSchedule(scheduled.window)
        ensureFullAt(scheduled.window, now: scheduled.now)
        retarget(scheduled.now, from: hardware.strength() ?? applied ?? percent, end: scheduled.window.end)
        return .retargeted
      }
      if case .early = phase {
        syncSchedule(scheduled.window)
        retarget(scheduled.now, from: hardware.strength() ?? applied ?? percent, end: scheduled.window.end, early: true)
        return .retargeted
      }
    }
    return .saved
  }

  /// Socket `ramp`: save Full at even when the schedule is Off or Sunset, and
  /// leave strength alone then. Custom paths match setFullAt.
  @discardableResult
  func setFullAtFromCommand(_ minute: Int) -> FullAtOutcome {
    guard isLicensed else { return .locked }
    guard let clock = Minute(minute) else { return .invalid }
    if customNow() == nil {
      guard rememberFullAt(clock) else {
        notify(.couldNotSaveTime)
        return .saveFailed
      }
      tonight.fullAt = nil
      return .saved
    }
    return setFullAt(minute)
  }

  /// Slider release and hotkeys. False, with nothing changed, when the write fails.
  /// When `peak` is given (a drag that rose above the release point), max is raised
  /// once before retargeting so the ramp never bounces through a lower max.
  @discardableResult
  func applyWarmth(_ warmth: Warmth, max peak: Int? = nil) -> Bool {
    guard let stored = hardware.write(warmth) else { return false }
    guard isLicensed else {
      clear()
      applied = warmth.percent == 0 ? nil : stored
      return true
    }
    let scheduled = customNow()
    let inWindow = scheduled.map { $0.window.contains($0.now) } ?? false
    if warmth.percent == 0 {
      applied = nil
      if inWindow {
        phase = .suspended
      } else {
        phase = .idle
        tonight.fullAt = nil
      }
      if let peak {
        raiseMax(Swift.min(peak, 100))
      }
      return true
    }
    let targetMax = peak.map { Swift.max(warmth.percent, Swift.min($0, 100)) } ?? warmth.percent
    raiseMax(targetMax)
    if let scheduled, inWindow {
      syncSchedule(scheduled.window)
      ensureFullAt(scheduled.window, now: scheduled.now)
      retarget(scheduled.now, from: stored, end: scheduled.window.end)
    } else if case .early = phase, let scheduled {
      syncSchedule(scheduled.window)
      retarget(scheduled.now, from: stored, end: scheduled.window.end, early: true)
    } else if phase == .suspended {
      phase = .idle
    }
    applied = stored
    return true
  }

  /// The 60s timer.
  func tick() {
    lastTickReading = nil
    guard let status = hardware.nightShift() else { return }
    guard isLicensed else {
      if phase != .idle { clear() }
      return
    }
    guard status.mode == .custom, let window = status.window else {
      if !loggedSchedule {
        log.info("evening ramp needs a Custom Night Shift schedule")
        loggedSchedule = true
      }
      clear()
      tonight = Tonight()
      return
    }
    loggedSchedule = false
    guard let now = hardware.minuteNow() else { return }
    let scheduleChanged = tonight.scheduleStart != window.start || tonight.scheduleEnd != window.end
    if scheduleChanged {
      // Unlike clear(), keeps applied: a new start or end is not a manual change.
      tonight = Tonight(scheduleStart: window.start, scheduleEnd: window.end)
      phase = .idle
    }

    if !window.contains(now) {
      if case .early(let glide) = phase, settings.fullAtClock != nil {
        guard status.enabled else {
          phase = .suspended
          applied = nil
          lastTickReading = .off
          return
        }
        guard let current = hardware.strength() else { return }
        glideStep(now, glide, current: current, end: window.end, early: true)
        lastTickReading = reading(strength: applied ?? current, enabled: true)
        return
      }
      clear()
      let until = window.minutesUntilStart(from: now)
      if !(1...Self.armMinutes).contains(until) {
        tonight.armedStart = nil
        tonight.preArmStrength = nil
      } else if !status.enabled, tonight.armedStart != window.start {
        let preArm = hardware.strength()
        if hardware.arm() {
          tonight.armedStart = window.start
          tonight.preArmStrength = preArm
        }
      }
      return
    }

    if case .early(let glide) = phase { phase = .gliding(glide) }
    guard status.enabled else {
      phase = .suspended
      applied = nil
      lastTickReading = .off
      return
    }
    guard let current = hardware.strength() else { return }
    let armedTonight = tonight.armedStart == window.start
    let preArmStrength = armedTonight ? tonight.preArmStrength : nil
    tonight.armedStart = nil
    tonight.preArmStrength = nil
    if scheduleChanged, applied != nil, phase == .idle, settings.max != nil {
      ensureFullAt(window, now: now)
      retarget(now, from: current, end: window.end)
      lastTickReading = reading(strength: applied ?? current, enabled: true)
      return
    }
    if phase == .suspended || (phase == .idle && settings.max == nil) {
      let adoptCandidate: Int
      if settings.max == nil, armedTonight {
        adoptCandidate = current >= 2
          ? current
          : (preArmStrength.flatMap { (2...100).contains($0) ? $0 : nil } ?? Self.unsetMax)
      } else {
        adoptCandidate = (1...100).contains(current) ? current : Self.unsetMax
      }
      guard adoptCurrentMax(adoptCandidate) else {
        lastTickReading = reading(strength: current, enabled: true)
        return
      }
      if phase == .suspended {
        raiseMax(current)
      }
      ensureFullAt(window, now: now)
      retarget(now, from: current, end: window.end)
      lastTickReading = reading(strength: applied ?? current, enabled: true)
      return
    }
    if phase == .idle { beginEvening(window, now: now) }
    guard let glide = phase.glide else {
      lastTickReading = reading(strength: current, enabled: true)
      return
    }
    glideStep(now, glide, current: current, end: window.end, early: false)
    lastTickReading = reading(strength: applied ?? current, enabled: true)
  }

  /// The Max slider.
  @discardableResult
  func setMax(_ percent: Int) -> MaxOutcome {
    guard isLicensed else { return .locked }
    guard (1...100).contains(percent) else { return .invalid }
    guard rememberMax(percent) else { return .saveFailed }
    if let scheduled = customNow(), scheduled.status.enabled {
      if scheduled.window.contains(scheduled.now) {
        syncSchedule(scheduled.window)
        ensureFullAt(scheduled.window, now: scheduled.now)
        // Glides to a lower max instead of jumping.
        retarget(scheduled.now, from: hardware.strength() ?? applied ?? percent, end: scheduled.window.end)
        return .retargeted
      }
      if case .early = phase {
        syncSchedule(scheduled.window)
        retarget(scheduled.now, from: hardware.strength() ?? applied ?? percent, end: scheduled.window.end, early: true)
        return .retargeted
      }
    }
    // #37: outside the window a max below the current warmth caps it now.
    if hardware.nightShift()?.enabled == true, let current = hardware.strength(), current > percent,
      let capped = Warmth(percent), let stored = hardware.write(capped)
    {
      applied = stored
      return .capped
    }
    return .saved
  }

  /// The Full at picker. Custom only (#37), unlike the daemon.
  @discardableResult
  func setFullAt(_ minute: Int) -> FullAtOutcome {
    guard isLicensed else { return .locked }
    guard let clock = Minute(minute) else { return .invalid }
    guard let scheduled = customNow() else { return .needsCustomSchedule }
    let (status, window, now) = (scheduled.status, scheduled.window, scheduled.now)

    if !window.contains(now), window.isAhead(of: now, clock: clock) {
      guard rememberFullAt(clock) else {
        notify(.couldNotSaveTime)
        return .saveFailed
      }
      let current = hardware.strength() ?? applied ?? 0
      let adoptCandidate: Int
      if !status.enabled, tonight.armedStart == window.start, current <= 1 {
        adoptCandidate = tonight.preArmStrength.flatMap { (2...100).contains($0) ? $0 : nil } ?? Self.unsetMax
      } else {
        adoptCandidate = (1...100).contains(current) ? current : Self.unsetMax
      }
      guard adoptCurrentMax(adoptCandidate) else {
        if case .early = phase { phase = .idle }
        tonight.fullAt = nil
        return .saved
      }
      let fromValue: Int
      if !status.enabled {
        guard let warmth = Warmth(1), let stored = hardware.write(warmth) else {
          if case .early = phase { phase = .idle }
          tonight.fullAt = nil
          return .saved
        }
        applied = stored
        fromValue = stored
      } else {
        fromValue = Swift.max(current, 1)
      }
      syncSchedule(window)
      tonight.armedStart = nil
      tonight.preArmStrength = nil
      tonight.fullAt = clock
      retarget(now, from: fromValue, end: window.end, early: true)
      return .early
    }
    guard window.admits(fullAt: clock) else {
      notify(.outsideSchedule)
      return .refusedOutsideSchedule
    }
    guard rememberFullAt(clock) else {
      notify(.couldNotSaveTime)
      return .saveFailed
    }
    guard window.contains(now), status.enabled else {
      if case .early = phase {
        phase = .idle
        applied = nil
      }
      tonight.fullAt = nil
      return .saved
    }
    var current = hardware.strength() ?? applied ?? 0
    let adoptCandidate: Int
    if settings.max == nil, tonight.armedStart == window.start, current <= 1 {
      adoptCandidate = tonight.preArmStrength.flatMap { (2...100).contains($0) ? $0 : nil } ?? Self.unsetMax
    } else {
      adoptCandidate = (1...100).contains(current) ? current : Self.unsetMax
    }
    guard adoptCurrentMax(adoptCandidate) else { return .saved }
    syncSchedule(window)
    tonight.armedStart = nil
    tonight.preArmStrength = nil
    tonight.fullAt = clock
    let until = Int(minutesBetween(now.c, clock.c))
    let untilEnd = Int(minutesBetween(now.c, window.end.c))
    if until == 0 || until > untilEnd {
      if let max = settings.max {
        guard let stored = hardware.write(max) else { return .saved }
        applied = stored
        current = stored
      }
      phase = .gliding(Glide(from: now, value: Swift.max(current, 1), to: now))
      announce(now)
      return .heldAtMax
    }
    retarget(now, from: Swift.max(current, 1), end: window.end)
    return .retargeted
  }

  /// Reconciles ramp state after system wake or a wall-clock jump.
  func handleClockOrWakeChange() {
    guard isLicensed else {
      tonight.armedStart = nil
      tonight.preArmStrength = nil
      if phase != .idle { clear() }
      return
    }
    guard let scheduled = customNow() else {
      tonight.armedStart = nil
      tonight.preArmStrength = nil
      clear()
      return
    }
    let scheduleChanged =
      tonight.scheduleStart != scheduled.window.start
      || tonight.scheduleEnd != scheduled.window.end
    if !scheduled.window.contains(scheduled.now) {
      if scheduleChanged {
        syncSchedule(scheduled.window)
        clear()
      }
      let until = scheduled.window.minutesUntilStart(from: scheduled.now)
      if tonight.armedStart != scheduled.window.start || !(1...Self.armMinutes).contains(until) {
        tonight.armedStart = nil
        tonight.preArmStrength = nil
      }
      if case .early(let glide) = phase,
        let clock = settings.fullAtClock,
        scheduled.status.enabled
      {
        if scheduled.window.isAhead(of: scheduled.now, clock: clock) {
          let current = hardware.strength() ?? applied ?? 1
          retarget(
            scheduled.now,
            from: Swift.max(current, 1),
            end: scheduled.window.end,
            early: true,
            announced: glide.announced
          )
          return
        }
        if minutesBetween(glide.fromMinute.c, scheduled.now.c) <= minutesBetween(glide.fromMinute.c, scheduled.window.start.c) {
          var current = hardware.strength() ?? applied ?? 0
          if let max = settings.max {
            guard let stored = hardware.write(max) else { return }
            applied = stored
            current = stored
          }
          var held = Glide(from: scheduled.now, value: Swift.max(current, 1), to: scheduled.now)
          held.announced = glide.announced
          phase = .early(held)
          announce(scheduled.now)
          return
        }
      }
      clear()
      return
    }
    let previousAnnounced = scheduleChanged ? 0 : (phase.glide?.announced ?? 0)
    if scheduleChanged {
      syncSchedule(scheduled.window)
      phase = .idle
    }
    if !scheduled.status.enabled {
      phase = .suspended
      applied = nil
      return
    }
    if phase == .suspended {
      return
    }
    if settings.max != nil, let current = hardware.strength() ?? applied {
      tonight.armedStart = nil
      tonight.preArmStrength = nil
      ensureFullAt(scheduled.window, now: scheduled.now)
      retarget(
        scheduled.now,
        from: Swift.max(current, 1),
        end: scheduled.window.end,
        announced: previousAnnounced
      )
    }
  }

  private func syncSchedule(_ window: ScheduleWindow) {
    if tonight.scheduleStart != window.start || tonight.scheduleEnd != window.end {
      let keepArm = tonight.armedStart == window.start
      tonight = Tonight(
        scheduleStart: window.start,
        scheduleEnd: window.end,
        armedStart: keepArm ? tonight.armedStart : nil,
        preArmStrength: keepArm ? tonight.preArmStrength : nil
      )
    }
  }

  /// Keeps tonight's schedule start and arm, so a cleared ramp does not re-arm.
  private func clear() {
    phase = .idle
    applied = nil
    tonight.fullAt = nil
  }

  private func customNow() -> (status: NightShiftStatus, window: ScheduleWindow, now: Minute)? {
    guard let now = hardware.minuteNow(), let status = hardware.nightShift(),
      status.mode == .custom, let window = status.window
    else { return nil }
    return (status, window, now)
  }

  private func retarget(
    _ now: Minute,
    from value: Int,
    end: Minute,
    early: Bool = false,
    announced: Int = 0
  ) {
    let from = Swift.min(Swift.max(value, 1), 100)
    let to =
      from == maxValue
      ? now
      : Minute(nsGlideEnd(now.c, end.c, Int32(tonight.fullAt?.value ?? -1), Int32(Self.glideMinutes))) ?? now
    var glide = Glide(from: now, value: from, to: to)
    glide.announced = Swift.min(Swift.max(announced, 0), 3)
    applied = Swift.min(Swift.max(value, 0), 100)
    phase = early ? .early(glide) : .gliding(glide)
    announce(now)
  }

  private func glideStep(_ now: Minute, _ glide: Glide, current: Int, end: Minute, early: Bool) {
    var glide = glide
    let elapsed = Int(minutesBetween(glide.fromMinute.c, now.c))
    let maxForward = Int(minutesBetween(glide.fromMinute.c, end.c))
    if maxForward > 0, elapsed > maxForward {
      retarget(now, from: current, end: end, early: early, announced: glide.announced)
      guard let retargeted = phase.glide else { return }
      glide = retargeted
    }
    if let applied, current != applied {
      raiseMax(current)
      retarget(now, from: current, end: end, early: early)
      // The daemon's early path writes the retargeted glide in the same tick.
      guard early, let retargeted = phase.glide else { return }
      glide = retargeted
    }
    let value = glide.value(at: now, max: maxValue)
    if let applied,
      (glide.fromValue <= maxValue && value < applied)
        || (glide.fromValue > maxValue && value > applied)
    {
      retarget(now, from: current, end: end, early: early, announced: glide.announced)
      return
    }
    if value != applied, let warmth = Warmth(value), let stored = hardware.write(warmth) {
      applied = stored
    }
    if applied != nil { announce(now) }
  }

  private func beginEvening(_ window: ScheduleWindow, now: Minute) {
    guard settings.max != nil else { return }
    ensureFullAt(window, now: now)
    guard let fullAt = tonight.fullAt else { return }
    phase = .gliding(Glide(from: window.start, value: 1, to: fullAt))
  }

  private func ensureFullAt(_ window: ScheduleWindow, now: Minute) {
    guard tonight.fullAt == nil else { return }
    let saved = Int32(settings.fullAtClock?.value ?? -1)
    tonight.fullAt = Minute(nsDefaultFullAt(window.start.c, window.end.c, saved, now.c))
  }

  /// Max only rises on its own: a manual warmth above it becomes the new max.
  private func raiseMax(_ value: Int) {
    guard value >= 1 else { return }
    if settings.max == nil || value > maxValue { _ = rememberMax(value) }
  }

  private func adoptCurrentMax(_ current: Int) -> Bool {
    if settings.max != nil { return true }
    guard (1...100).contains(current) else { return false }
    return rememberMax(current)
  }

  private func rememberMax(_ value: Int) -> Bool {
    guard (1...100).contains(value), let max = Warmth(value), files.writeMax(value) else {
      log.error("failed to save max")
      return false
    }
    settings.max = max
    return true
  }

  private func rememberFullAt(_ clock: Minute) -> Bool {
    guard files.writeFullAt(clock.value) else {
      log.error("failed to save full at")
      return false
    }
    settings.fullAtClock = clock
    return true
  }

  private func announce(_ now: Minute) {
    guard var glide = phase.glide, glide.announced < 3 else { return }
    let stage = glide.stage(at: now)
    guard stage > glide.announced else { return }
    glide.announced = stage
    switch phase {
    case .early: phase = .early(glide)
    case .gliding: phase = .gliding(glide)
    case .idle, .suspended: return
    }
    let warmth = applied ?? glide.fromValue
    let reaching = warmth == maxValue || stage >= 3 ? nil : glide.toMinute
    notify(.progress(warmth, max: maxValue, reaching: reaching))
  }
}
