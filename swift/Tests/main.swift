import Foundation

var failures = 0

@MainActor
func check(_ ok: Bool, _ what: String) {
  if !ok {
    print("FAIL: \(what)")
    failures += 1
  }
}

check(Warmth(0) != nil && Warmth(100) != nil, "0 and 100 are warmth values")
check(Warmth(-1) == nil && Warmth(101) == nil, "values outside 0...100 are rejected")

check(reading(strength: 50, enabled: true) == .on(Warmth(50)!), "enabled at 50 reads as on at 50")
check(reading(strength: 50, enabled: false) == .off, "disabled reads as off whatever the strength")
check(reading(strength: 50, enabled: nil) == .unreadable, "an unreadable status reads as unreadable")
check(reading(strength: nil, enabled: true) == .unreadable, "an unreadable strength reads as unreadable")
check(reading(strength: 101, enabled: true) == .unreadable, "a strength outside 0...100 reads as unreadable")
check(reading(strength: nil, enabled: false) == .unreadable, "a failed strength reads as unreadable even when disabled")
check(reading(strength: 0, enabled: true) == .on(Warmth(0)!), "enabled at 0 reads as on at 0")

check(menuTitle(for: .on(Warmth(1)!)) == "1%", "on at 1 reads as 1%")
check(menuTitle(for: .on(Warmth(100)!)) == "100%", "on at 100 reads as 100%")
check(menuTitle(for: .off) == "Off", "off reads as Off")
check(menuTitle(for: .unreadable) == "Unavailable", "a failed read says so")
check(menuTitle(for: .unavailable) == "Night Shift is unavailable", "a missing client says so in the menu")
check(menuTitle(for: reading(strength: 0, enabled: true)) == "0%", "on at 0 reads as 0%, not Off")

check(sliderState(for: .on(Warmth(40)!)) == SliderState(isEnabled: true, value: 40), "on moves the slider to its warmth")
check(sliderState(for: .off) == SliderState(isEnabled: true, value: 0), "off moves the slider to 0")
check(sliderState(for: .unreadable) == SliderState(isEnabled: false, value: nil), "a failed read disables the slider and leaves it")
check(sliderState(for: .unavailable) == SliderState(isEnabled: false, value: nil), "a missing client disables the slider and leaves it")

// Stands in for WarmthClient on the menu side: one object that the menu
// reads and stages through and the ramp writes through, as in the app. A write
// that fails leaves it unchanged, as a failed applyStrength does. Schedule and
// license come from FakeControls so the menu and the ramp agree. The Custom
// window is 9:00-12:00 and it is 13:00, outside it.
@MainActor
final class FakeSource: WarmthSource, RampHardware {
  var held: WarmthReading
  var applyWorks = true
  var applied: [Int] = []
  var staged: [Int] = []
  weak var controls: FakeControls?

  init(_ held: WarmthReading) {
    self.held = held
  }

  var readCount = 0
  var nightShiftCount = 0
  var armCount = 0

  func read() -> WarmthReading {
    readCount += 1
    return held
  }

  func stage(_ warmth: Warmth) {
    staged.append(warmth.percent)
    held = .on(warmth)
  }

  func nightShift() -> NightShiftStatus? {
    nightShiftCount += 1
    let mode = controls?.schedule ?? .off
    let window = mode == .custom ? ScheduleWindow(start: Minute(9 * 60)!, end: Minute(12 * 60)!) : nil
    if case .on = held { return NightShiftStatus(mode: mode, window: window, enabled: true) }
    return NightShiftStatus(mode: mode, window: window, enabled: false)
  }

  func strength() -> Int? {
    switch held {
    case .on(let warmth): warmth.percent
    case .off: 0
    case .unreadable, .unavailable: nil
    }
  }

  func write(_ warmth: Warmth) -> Int? {
    applied.append(warmth.percent)
    guard applyWorks else { return nil }
    held = warmth.percent >= 1 ? .on(warmth) : .off
    return warmth.percent
  }

  func arm() -> Bool {
    armCount += 1
    return true
  }
  func licensed() -> Bool { controls?.licensed ?? false }
  func minuteNow() -> Minute? { Minute(13 * 60) }
}

check(statusItemTitle(for: .on(Warmth(12)!), showWarmthInBar: true) == "12%", "the bar shows 12%")
check(statusItemTitle(for: .off, showWarmthInBar: true) == "Off", "the bar shows Off")
check(statusItemTitle(for: .on(Warmth(0)!), showWarmthInBar: true) == "0%", "the bar shows 0% when warmth is on at 0")
check(statusItemTitle(for: .unreadable, showWarmthInBar: true) == "", "a failed read leaves the bar untitled")
check(statusItemTitle(for: .unavailable, showWarmthInBar: true) == "", "a missing client leaves the bar untitled")
check(statusItemTitle(for: .on(Warmth(12)!), showWarmthInBar: false) == "", "the bar title stays empty when warmth in the bar is off")
check(menuBarTitleReveal(current: "50%", previous: "", visible: false) == MenuBarTitleReveal(text: "50%", visible: true), "a new percent is shown")
check(menuBarTitleReveal(current: "50%", previous: "50%", visible: true) == MenuBarTitleReveal(text: "50%", visible: true), "the same percent stays up while its time is running")
check(menuBarTitleReveal(current: "50%", previous: "50%", visible: false) == MenuBarTitleReveal(text: "50%", visible: false), "a refresh of the same percent stays hidden")
check(menuBarTitleReveal(current: "60%", previous: "50%", visible: false) == MenuBarTitleReveal(text: "60%", visible: true), "a changed percent is shown again")
check(menuBarTitleReveal(current: "", previous: "50%", visible: true) == MenuBarTitleReveal(text: "", visible: false), "turning the bar percent off hides it")
check(WarmthConstants.menuBarTitleSeconds == 3, "the bar percent hides after 3 seconds")
check(menuBarWarmthShown(in: "") && menuBarWarmthShown(in: "icon horizon\n"), "a menubar file without warmth stays shown")
check(menuBarWarmthShown(in: "warmth off\n") == false, "warmth off hides the bar percent")
check(menuBarText(setting: "warmth", value: "off", in: "icon horizon\n") == "icon horizon\nwarmth off\n", "warmth off keeps the other menubar lines")
check(barTint(in: "") == .accent && barTint(in: "icon horizon\n") == .accent, "a menubar file without tint follows the accent")
check(barTint(in: "tint accent\n") == .accent, "tint accent follows the accent")
check(barTint(in: "tint blue\n") == .primary(.blue), "tint blue is the blue primary")
check(barTint(in: "tint graphite\n") == .primary(.graphite), "tint graphite is the graphite primary")
check(barTint(in: "tint custom ff8000\n") == .custom(red: 255, green: 128, blue: 0), "a custom tint stores the picked color")
check(barTint(in: "tint custom FF00AA\n") == .custom(red: 255, green: 0, blue: 170), "a custom tint accepts uppercase hex")
check(barTint(in: "tint nope\n") == .accent && barTint(in: "tint custom zz\n") == .accent, "a bad tint line follows the accent")
check(
  menuBarText(setting: "tint", value: barTintText(.primary(.red)), in: "icon horizon\nwarmth on\n") == "icon horizon\ntint red\nwarmth on\n",
  "a primary tint keeps the other menubar lines"
)
check(
  menuBarText(setting: "tint", value: barTintText(.custom(red: 1, green: 2, blue: 3)), in: "warmth off\n") == "tint custom 010203\nwarmth off\n",
  "a custom tint is saved as hex"
)
check(
  menuBarText(setting: "warmth", value: "off", in: "tint blue\n") == "tint blue\nwarmth off\n",
  "warmth off keeps the tint line"
)

check(ScheduleMode.off.rawValue == 0 && ScheduleMode.sunsetToSunrise.rawValue == 1 && ScheduleMode.custom.rawValue == 2, "schedule raw values match CoreBrightness modes")

check(menuHeaderTitle(rampLicensed: false) == "Warmth", "unlicensed menu header reads Warmth")
check(menuHeaderTitle(rampLicensed: true) == "Warmth Pro", "licensed or trial menu header reads Warmth Pro")
check(rampControls(licensed: false, schedule: .custom) == RampControls(maxEnabled: false, fullAtEnabled: false, showsPro: true), "an unlicensed ramp is locked and badged")
check(rampControls(licensed: true, schedule: .off) == RampControls(maxEnabled: true, fullAtEnabled: false, showsPro: false), "a licensed Off schedule enables Max only")
check(rampControls(licensed: true, schedule: .sunsetToSunrise) == RampControls(maxEnabled: true, fullAtEnabled: true, showsPro: false), "Sunset to Sunrise enables Full at when licensed")
check(rampControls(licensed: true, schedule: .off) == RampControls(maxEnabled: true, fullAtEnabled: false, showsPro: false), "Off schedule keeps Full at disabled")
check(rampControls(licensed: true, schedule: .custom) == RampControls(maxEnabled: true, fullAtEnabled: true, showsPro: false), "Custom enables Full at")

check(maxSliderDisplay(saved: 40, warmth: .off) == MaxSliderDisplay(value: 40, text: "40%"), "a saved max is shown")
check(maxSliderDisplay(saved: 0, warmth: .on(Warmth(30)!)) == MaxSliderDisplay(value: 30, text: "—"), "no max shows the current warmth and a dash")
check(maxSliderDisplay(saved: 0, warmth: .off) == MaxSliderDisplay(value: 50, text: "—"), "no max while off shows 50 and a dash")
check(maxSliderDisplay(saved: 101, warmth: .on(Warmth(30)!)) == MaxSliderDisplay(value: 30, text: "—"), "a max outside 1...100 counts as unset")
check(maxFollowingWarmth(max: 50, warmth: 40) == 50, "warmth below max leaves max")
check(maxFollowingWarmth(max: 50, warmth: 50) == 50, "warmth equal to max leaves max")
check(maxFollowingWarmth(max: 50, warmth: 70) == 70, "warmth above max lifts max")
check([80, 40].reduce(50) { maxFollowingWarmth(max: $0, warmth: $1) } == 80, "a later lower warmth does not pull max down")

var clock = Calendar(identifier: .gregorian)
clock.timeZone = TimeZone(secondsFromGMT: 0)!
let day = clock.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 0))!
check(date(minute: -1, on: day, calendar: clock) == nil, "minute -1 is not a clock time")
check(date(minute: 1440, on: day, calendar: clock) == nil, "minute 1440 is not a clock time")
let eightThirty = date(minute: 8 * 60 + 30, on: day, calendar: clock)
check(eightThirty != nil && minute(of: eightThirty!, calendar: clock) == 510, "8:30 is minute 510")

check(collapsedSections(in: "brightness\nramp\n") == [.ramp], "a retired section name is dropped")
check(collapsedSections(in: "  appearance  \n\nramp") == [.appearance, .ramp], "ramp and appearance are the sections that stick")
check(collapsedSectionsText([.ramp, .appearance]) == "appearance\nramp\n", "sections are saved one name per line, sorted")
check(collapsedSectionsText([]) == "", "an expanded menu saves an empty section list")
check(collapsedSections(in: "schedule\n") == [.schedule], "schedule is a section")
check(collapsedSectionsText([.schedule, .ramp, .appearance]) == "appearance\nramp\nschedule\n", "schedule is saved with the other sections")

let live = MenuFiles.live()
check(live.maxURL.lastPathComponent == "max", "max file is named max")
check(live.fullURL.lastPathComponent == "full", "full file is named full")
check(live.sectionsURL.lastPathComponent == "sections", "collapse is stored in sections")
check(live.maxURL.deletingLastPathComponent().lastPathComponent == MenuFiles.swiftBundleID, "max uses the Swift app support folder")
check(live.fullURL.deletingLastPathComponent() == live.maxURL.deletingLastPathComponent(), "full sits next to max")
check(live.sectionsURL.deletingLastPathComponent() == live.maxURL.deletingLastPathComponent(), "sections sit next to max and full")
check(live.legacyMaxURL?.deletingLastPathComponent().lastPathComponent == "warmth", "a missing Swift max can come from the warmth folder")
check(live.legacyFullURL?.deletingLastPathComponent() == live.legacyMaxURL?.deletingLastPathComponent(), "the old full file sits next to the old max")

@MainActor
final class FakeControls {
  var schedule = ScheduleMode.custom
  var dark = false
  var tone: Bool? = true
  var licensed = true
  var scheduleWorks = true
  var schedules: [ScheduleMode] = []
  var darks: [Bool] = []
  var tones: [Bool] = []
  var customHours: CustomHours? = CustomHours(from: 22 * 60, to: 7 * 60)
  var customWrites: [(Int, Int)] = []
  var customWorks = true

  func facade(files: MenuFiles, warmth: FakeSource, showWarmthInBar: Bool = true) -> MenuFacade {
    warmth.controls = self
    return MenuFacade(
      warmth: warmth,
      ramp: RampEngine(hardware: warmth, files: files, notify: { _ in }),
      files: files,
      schedule: { self.schedule },
      changeSchedule: { mode in
        self.schedules.append(mode)
        guard self.scheduleWorks else { return false }
        self.schedule = mode
        return true
      },
      darkMode: { self.dark },
      changeDarkMode: { on in
        self.darks.append(on)
        self.dark = on
      },
      trueTone: { self.tone },
      changeTrueTone: { on in
        self.tones.append(on)
        self.tone = on
        return true
      },
      customWindow: { self.customHours },
      changeCustomWindow: { from, to in
        self.customWrites.append((from, to))
        guard self.customWorks, let hours = CustomHours(from: from, to: to) else { return false }
        self.customHours = hours
        return true
      },
      showWarmthInBar: showWarmthInBar
    )
  }
}

@MainActor
func menuTests() {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("nightshift-swift-menu-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let files = MenuFiles(
    maxURL: root.appendingPathComponent("max"),
    fullURL: root.appendingPathComponent("full"),
    sectionsURL: root.appendingPathComponent("sections")
  )
  check(files.readMax() == nil && files.readFullAt() == nil, "missing menu files read as unset")
  check(files.readCollapsed() == [.appearance], "a missing section list starts with appearance collapsed")
  check(files.writeMax(0) == false && files.readMax() == nil, "max rejects 0")
  check(files.writeMax(101) == false && files.readMax() == nil, "max rejects 101")
  check(files.writeMax(40) && files.readMax() == 40, "max 40 round-trips")
  check((try? String(contentsOf: files.maxURL, encoding: .utf8)) == "40\n", "max is saved as a decimal line")
  let mode = (try? FileManager.default.attributesOfItem(atPath: files.maxURL.path)[.posixPermissions] as? NSNumber)?.intValue
  check(mode == 0o600, "max is owner read/write only")
  try? Data("40x\n".utf8).write(to: files.maxURL)
  check(files.readMax() == nil, "a malformed max file is ignored")
  let legacy = root.appendingPathComponent("legacy", isDirectory: true)
  try? FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
  let carried = MenuFiles(
    maxURL: root.appendingPathComponent("saved-max"),
    fullURL: root.appendingPathComponent("saved-full"),
    sectionsURL: root.appendingPathComponent("saved-sections"),
    legacyMaxURL: legacy.appendingPathComponent("max"),
    legacyFullURL: legacy.appendingPathComponent("full")
  )
  try? Data("100\n".utf8).write(to: carried.legacyMaxURL!)
  try? Data("1320\n".utf8).write(to: carried.legacyFullURL!)
  check(carried.readMax() == 100, "a missing Swift max shows the saved nightshift max")
  check(carried.readFullAt() == 1320, "a missing Swift full shows the saved nightshift time")
  check(carried.writeMax(80) && carried.readMax() == 80, "a Swift max replaces the old file")
  try? Data("nope\n".utf8).write(to: carried.maxURL)
  check(carried.readMax() == nil, "a bad Swift max does not fall back to the old file")
  check(files.writeMax(40) && files.writeFullAt(510) && files.readFullAt() == 510, "full at 8:30 round-trips")
  check(files.writeFullAt(1440) == false && files.readFullAt() == 510, "full at rejects minute 1440")
  check(files.writeCollapsed([.appearance, .ramp]), "sections save")
  check(files.readCollapsed() == [.appearance, .ramp], "sections read back")
  check((try? String(contentsOf: files.sectionsURL, encoding: .utf8)) == "appearance\nramp\n", "sections keep the ramp and appearance names")
  check(files.writeCollapsed([.appearance, .ramp, .schedule]), "schedule collapse saves")
  check(files.readCollapsed() == [.appearance, .ramp, .schedule], "schedule collapse reads back")
  check((try? String(contentsOf: files.sectionsURL, encoding: .utf8)) == "appearance\nramp\nschedule\n", "schedule is stored with the other section names")
  check(files.writeCollapsed([.appearance, .ramp]), "schedule collapse test restores the earlier list")
  try? "brightness\n".write(to: files.sectionsURL, atomically: true, encoding: .utf8)
  check(files.readCollapsed().isEmpty, "brightness is not a section anymore")

  let source = FakeSource(.off)
  let controls = FakeControls()
  let facade = controls.facade(files: files, warmth: source)
  check(facade.snapshot().showWarmthInBar, "warmth in the bar defaults on")
  check(controls.facade(files: files, warmth: source, showWarmthInBar: false).snapshot().showWarmthInBar == false, "warmth in the bar can be off")

  let warmed = facade.apply(.setWarmth(Warmth(60)!))
  check(warmed.warmth == .on(Warmth(60)!) && source.applied == [60], "a release applies once through the ramp and shows the new warmth")
  check(facade.reply(to: "brightness", loginOn: { false }, setLogin: { _ in "failed" }) == "failed", "unknown socket lines reply failed")
  let status = facade.reply(to: "status", loginOn: { false }, setLogin: { _ in "failed" })
  check(status.split(separator: " ").count == 4 && status.hasPrefix("60 "), "status is four fields starting with current warmth")
  controls.licensed = false
  check(facade.reply(to: "max 70", loginOn: { false }, setLogin: { _ in "failed" }) == "locked", "unlicensed max replies locked")
  controls.licensed = true
  facade.stageWarmth(Warmth(55)!)
  facade.stageWarmth(Warmth(58)!)
  check(source.staged == [55, 58] && source.applied == [60], "a live drag stages without a full apply")
  let released = facade.apply(.setWarmth(Warmth(60)!))
  check(released.warmth == .on(Warmth(60)!) && source.staged == [55, 58] && source.applied == [60, 60], "release applies once after staging")
  let viaIntent = facade.apply(.stageWarmth(Warmth(61)!))
  check(viaIntent.warmth == .on(Warmth(61)!) && source.staged == [55, 58, 61] && source.applied == [60, 60], "the stage intent stages, never applies")
  _ = facade.apply(.setWarmth(Warmth(60)!))
  source.applied = [60]
  let capped = facade.apply(.setMax(40))
  check(capped.maxPercent == 40 && capped.warmth == .on(Warmth(40)!) && source.applied == [60, 40], "a max below the current warmth applies that warmth")
  check(controls.schedules.isEmpty && controls.darks.isEmpty && controls.tones.isEmpty, "setting max does not change schedule, Dark mode, or True Tone")
  source.held = .on(Warmth(20)!)
  let kept = facade.apply(.setMax(40))
  check(kept.warmth == .on(Warmth(20)!) && source.applied == [60, 40], "a max above the current warmth leaves warmth alone")
  controls.licensed = false
  let blocked = facade.apply(.setMax(70))
  check(blocked.maxPercent == 40 && blocked.rampLicensed == false, "an unlicensed max change is ignored")
  controls.licensed = true
  controls.schedule = .sunsetToSunrise
  let sunset = facade.apply(.setFullAt(600))
  check(sunset.fullAtMinute == 510, "Sunset to Sunrise does not change Full at")
  controls.schedule = .off
  let off = facade.apply(.setFullAt(600))
  check(off.fullAtMinute == 510, "Off does not change Full at")
  controls.schedule = .custom
  let timed = facade.apply(.setFullAt(600))
  check(timed.fullAtMinute == 600, "Custom saves Full at")
  controls.licensed = false
  let lockedTime = facade.apply(.setFullAt(90))
  check(lockedTime.fullAtMinute == 600, "an unlicensed Full at change is ignored")
  controls.licensed = true

  controls.scheduleWorks = false
  let stuck = facade.apply(.setSchedule(.off))
  check(stuck.schedule == .custom && controls.schedules == [.off], "a failed setMode leaves the schedule as it was")
  controls.scheduleWorks = true
  let switched = facade.apply(.setSchedule(.off))
  check(switched.schedule == .off && controls.schedules == [.off, .off], "Off is sent as setMode")
  check(facade.snapshot().customHours == CustomHours(from: 22 * 60, to: 7 * 60), "custom hours come from the schedule window")
  let savedHours = facade.apply(.setCustomHours(from: 23 * 60, to: 6 * 60))
  check(savedHours.customHours == CustomHours(from: 23 * 60, to: 6 * 60), "Turn On and Turn Off are saved together")
  controls.customWorks = false
  let keptHours = facade.apply(.setCustomHours(from: 60, to: 120))
  check(keptHours.customHours == CustomHours(from: 23 * 60, to: 6 * 60), "a failed schedule write keeps the old hours")
  controls.customWorks = true
  let rejected = facade.apply(.setCustomHours(from: -1, to: 60))
  check(rejected.customHours == CustomHours(from: 23 * 60, to: 6 * 60) && controls.customWrites.count == 2, "a time outside the day is not written")

  let dark = facade.apply(.setDarkMode(true))
  check(dark.darkModeOn && controls.darks == [true], "Dark mode is sent on")
  controls.tone = nil
  let hidden = facade.apply(.setTrueTone(true))
  check(hidden.trueTone == nil && controls.tones.isEmpty, "unsupported True Tone is left alone")
  controls.tone = false
  let tone = facade.apply(.setTrueTone(true))
  check(tone.trueTone == true && controls.tones == [true], "True Tone is sent on")

  // Socket command replies via MenuFacade.reply.
  check(facade.reply(to: "50", loginOn: { false }, setLogin: { _ in "on" }) == "50", "reply warmth 50")
  check(facade.reply(to: "0", loginOn: { false }, setLogin: { _ in "on" }) == "0", "reply warmth 0")
  check(facade.reply(to: "schedule sunset", loginOn: { false }, setLogin: { _ in "on" }) == "sunset", "reply schedule sunset")
  check(facade.reply(to: "schedule", loginOn: { false }, setLogin: { _ in "on" }) == "sunset", "reply schedule reads current mode")
  check(facade.reply(to: "login on", loginOn: { false }, setLogin: { _ in "approval" }) == "approval", "reply login approval")
  check(facade.reply(to: "dark on", loginOn: { false }, setLogin: { _ in "on" }) == "on", "reply dark on")
  controls.tone = nil
  check(facade.reply(to: "tone on", loginOn: { false }, setLogin: { _ in "on" }) == "unsupported", "reply tone unsupported when nil")
  controls.tone = false
  check(facade.reply(to: "tone on", loginOn: { false }, setLogin: { _ in "on" }) == "on", "reply tone on")

  let closed = facade.apply(.toggle(.ramp))
  check(closed.collapsed == [.ramp], "ramp collapses")
  let both = facade.apply(.toggle(.appearance))
  check(both.collapsed == [.ramp, .appearance], "appearance collapses too")
  let opened = facade.apply(.toggle(.ramp))
  check(opened.collapsed == [.appearance], "ramp opens again")
  let scheduleClosed = facade.apply(.toggle(.schedule))
  check(scheduleClosed.collapsed == [.appearance, .schedule], "schedule collapses")
  let scheduleOpen = facade.apply(.toggle(.schedule))
  check(scheduleOpen.collapsed == [.appearance], "schedule opens again")

  let fails = FakeSource(.on(Warmth(30)!))
  fails.applyWorks = false
  let afterFail = controls.facade(files: files, warmth: fails).apply(.setWarmth(Warmth(60)!))
  check(afterFail.warmth == .on(Warmth(30)!) && fails.applied == [60], "a failed apply shows the warmth actually held")
  check(sliderState(for: afterFail.warmth) == SliderState(isEnabled: true, value: 30), "a failed apply moves the slider back")

  let reread = controls.facade(files: files, warmth: source).snapshot()
  check(reread.collapsed == [.appearance], "collapse is read back from the Swift folder")
  check(!reread.collapsed.contains(.ramp), "an open ramp is not listed")

  let customHours = CustomHours(from: 22 * 60, to: 7 * 60)
  check(scheduleHoursText(.off, hours: nil) == "—", "Off has no hours line")
  check(scheduleHoursText(.sunsetToSunrise, hours: customHours) == "Sunset – Sunrise", "Sunset hours ignore the custom window")
  check(scheduleHoursText(.custom, hours: nil) == "—", "Custom without a window has no hours line")
  let customLine = scheduleHoursText(.custom, hours: customHours)
  check(customLine != "—" && customLine.contains("–"), "Custom hours use the saved window")

  var screenReads = 0
  var scheduleReads = 0
  var windowReads = 0
  source.readCount = 0
  source.nightShiftCount = 0
  let once = MenuFacade(
    warmth: source,
    ramp: RampEngine(hardware: source, files: files, notify: { _ in }),
    files: files,
    schedule: {
      scheduleReads += 1
      return .off
    },
    changeSchedule: { _ in false },
    darkMode: { false },
    changeDarkMode: { _ in },
    trueTone: { nil },
    changeTrueTone: { _ in false },
    customWindow: {
      windowReads += 1
      return nil
    },
    changeCustomWindow: { _, _ in false },
    screen: {
      screenReads += 1
      return NightShiftScreen(
        warmth: .on(Warmth(40)!),
        schedule: .custom,
        customHours: customHours,
        status: NightShiftStatus(
          mode: .custom,
          window: ScheduleWindow(start: Minute(22 * 60)!, end: Minute(7 * 60)!),
          enabled: true
        )
      )
    }
  )
  let onceSnap = once.snapshot()
  check(screenReads == 1, "a snapshot reads Night Shift once")
  check(
    scheduleReads == 0 && windowReads == 0 && source.readCount == 0 && source.nightShiftCount == 0,
    "that read supplies schedule, hours, warmth, and Full at"
  )
  check(
    onceSnap.warmth == WarmthReading.on(Warmth(40)!) && onceSnap.schedule == ScheduleMode.custom,
    "the snapshot shows that read"
  )
  check(onceSnap.customHours == customHours, "custom hours come from that read")
  check(onceSnap.fullAtMinute == 7 * 60, "Full at uses that read's window")
  _ = once.warmthAfterTick()
  check(screenReads == 1 && scheduleReads == 0 && windowReads == 0, "the closed-menu tick does not read the menu again")
  check(source.readCount == 1, "the closed-menu tick reads warmth for the bar")
}

menuTests()

check(shouldStaySnapped(raw: 48, snapped: false) && shouldStaySnapped(raw: 52, snapped: false), "within 2 of mid catches")
check(!shouldStaySnapped(raw: 47, snapped: false) && !shouldStaySnapped(raw: 53, snapped: false), "3 away is not caught")
check(shouldStaySnapped(raw: 50, snapped: false), "mid catches")
check(shouldStaySnapped(raw: 47, snapped: true) && shouldStaySnapped(raw: 53, snapped: true), "once caught, holds through 47...53")
check(!shouldStaySnapped(raw: 46, snapped: true) && !shouldStaySnapped(raw: 54, snapped: true), "4 away lets go")
check(!shouldStaySnapped(raw: 0, snapped: true) && !shouldStaySnapped(raw: 100, snapped: false), "ends never snap")
// Feeds a drag's raw values through the magnet and returns the snapped state after each.
func snapTrace(_ raws: [Int]) -> [Bool] {
  var snapped = false
  return raws.map { raw in
    snapped = shouldStaySnapped(raw: raw, snapped: snapped)
    return snapped
  }
}
check(snapTrace([46, 45, 46, 45, 46]) == [false, false, false, false, false], "wobbling at 45/46 outside the catch zone never flips")
check(snapTrace([48, 47, 48, 47, 48]) == [true, true, true, true, true], "wobbling at 47/48 once caught stays at mid")
check(snapTrace([40, 48, 52, 53, 54, 53]) == [false, true, true, true, false, false], "crossing mid sticks once, then lets go cleanly")
check(shouldStaySnapped(raw: 11, snapped: false, mid: 10, enter: 1, exit: 2) && !shouldStaySnapped(raw: 12, snapped: true, mid: 10, enter: 1, exit: 2), "mid, enter and exit are parameters")

// WarmthHold: press steps once, release commits dirty percent.
do {
  var hold = WarmthHold()
  let first = hold.press(direction: 1, startingPercent: 40, keyCode: 0x18, keyReadable: false)
  check(first == 45, "raise from 40 -> 45")
  let second = hold.tick()
  check(second == 50, "hold tick 45 -> 50")
  let commit = hold.release()
  check(commit == 50, "release commits 50")
  check(hold.direction == 0, "hold cleared")
}

do {
  var hold = WarmthHold()
  _ = hold.press(direction: -1, startingPercent: 3, keyCode: 0x1B, keyReadable: false)
  check(hold.percent == 0, "lower from 3 clamps to 0")
  let commit = hold.release()
  check(commit == 0, "release commits clamped 0")
}

check(WarmthHold.stepped(from: 98, direction: 1) == 100, "98 + 5 clamps to 100")
check(WarmthHold.stepped(from: 100, direction: 1) == 100, "100 raise stays 100")
check(WarmthHold.stepped(from: 2, direction: -1) == 0, "2 - 5 clamps to 0")

// Stands in for WarmthClient. A failed write leaves strength and enabled
// as they were, as a failed applyStrength does.
@MainActor
final class FakeHardware: RampHardware {
  var mode = ScheduleMode.custom
  var start = 21 * 60
  var end = 7 * 60
  var enabled = true
  var current: Int? = 1
  var now = 21 * 60
  var isLicensed = true
  var writeWorks = true
  var writes: [Int] = []
  var arms = 0
  var nightShiftReads = 0

  var isWeekend = false
  var fakeDate = Date(timeIntervalSince1970: 1_800_000_000)

  func nightShift() -> NightShiftStatus? {
    nightShiftReads += 1
    let window = (mode == .custom || mode == .sunsetToSunrise)
      ? ScheduleWindow(start: Minute(start)!, end: Minute(end)!)
      : nil
    return NightShiftStatus(mode: mode, window: window, enabled: enabled)
  }

  func isWeekendNow() -> Bool { isWeekend }
  func nowDate() -> Date { fakeDate }

  func strength() -> Int? { current }

  func write(_ warmth: Warmth) -> Int? {
    guard writeWorks else { return nil }
    writes.append(warmth.percent)
    current = warmth.percent
    enabled = warmth.percent >= 1
    return warmth.percent
  }

  func arm() -> Bool {
    arms += 1
    current = 1
    return true
  }

  func licensed() -> Bool { isLicensed }
  func minuteNow() -> Minute? { Minute(now) }
}

@MainActor
func rampTests() {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("nightshift-swift-ramp-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let files = MenuFiles(
    maxURL: root.appendingPathComponent("max"),
    fullURL: root.appendingPathComponent("full"),
    sectionsURL: root.appendingPathComponent("sections")
  )

  let hw = FakeHardware()
  var notices: [RampNotice] = []
  let ramp = RampEngine(hardware: hw, files: files, notify: { notices.append($0) })

  hw.nightShiftReads = 0
  _ = ramp.statusWire()
  check(hw.nightShiftReads == 1, "status reads Night Shift once")
  let known = hw.nightShift()
  let readsAfterKnown = hw.nightShiftReads
  let fromKnown = ramp.shownFullAt(status: known, now: Minute(hw.now))
  check(hw.nightShiftReads == readsAfterKnown, "Full at keeps the status it was given")
  check(fromKnown == ramp.shownFullAt(), "Full at from that status matches a fresh read")
  check(hw.nightShiftReads == readsAfterKnown + 1, "a fresh Full at reads Night Shift once")

  hw.enabled = false
  hw.current = 0
  hw.now = 20 * 60 + 57
  ramp.tick()
  check(hw.arms == 0, "3 minutes before turn-on does not arm")
  hw.now = 20 * 60 + 58
  ramp.tick()
  check(hw.arms == 1 && hw.current == 1, "2 minutes before turn-on arms 1%")
  check(!hw.enabled && hw.writes.isEmpty, "arming stages strength only, Night Shift stays off")
  hw.now = 20 * 60 + 59
  ramp.tick()
  check(hw.arms == 1, "arming runs once per turn-on")

  check(ramp.setMax(60) == .saved && files.readMax() == 60, "max 60 outside the window is saved")
  check(hw.writes.isEmpty, "a max outside the window with Night Shift off writes no warmth")
  check(ramp.shownFullAt() == 4 * 60 + 59 && files.readFullAt() == nil, "before the evening, Full at previews 4:59 without saving")

  hw.enabled = true
  hw.now = 21 * 60 + 5
  ramp.tick()
  let evening = ramp.phase.glide
  check(evening?.fromMinute == Minute(21 * 60) && evening?.fromValue == 1, "the evening glide starts at turn-on from 1%")
  check(evening?.toMinute == Minute(5 * 60 + 5), "with no Full at the climax is 8 hours after 21:05")
  check(files.readFullAt() == nil && ramp.shownFullAt() == 5 * 60 + 5, "Full at shows 5:05 and does not save it")
  let climbing = ramp.statusWire()
  check(climbing?.state == "ramping" && climbing?.full == 5 * 60 + 5, "status carries 5:05 while climbing")
  check(hw.writes == [1], "21:05 writes 1 + 59*5/485 = 1")
  hw.now = 22 * 60
  ramp.tick()
  check(hw.writes == [1, 8], "22:00 writes 1 + 59*60/485 = 8")
  check(ramp.shownFullAt() == 5 * 60 + 5 && files.readFullAt() == nil, "22:00 still shows 5:05, unsaved")

  hw.current = 45
  hw.now = 22 * 60 + 1
  ramp.tick()
  let drifted = ramp.phase.glide
  check(drifted?.fromMinute == Minute(22 * 60 + 1) && drifted?.fromValue == 45, "a manual 45% retargets from now at 45")
  check(drifted?.toMinute == Minute(5 * 60 + 5), "the retargeted glide still arrives at 5:05")
  check(hw.writes == [1, 8], "a drift tick writes nothing")
  check(ramp.settings.max == Warmth(60), "a manual warmth below max leaves max")

  let beforeFailedApply = ramp.phase
  hw.writeWorks = false
  check(!ramp.applyWarmth(Warmth(70)!), "a failed user write reports failure")
  check(ramp.phase == beforeFailedApply && ramp.settings.max == Warmth(60), "a failed user write leaves phase and max")
  hw.writeWorks = true
  hw.now = 22 * 60 + 2
  ramp.tick()
  check(ramp.phase.glide?.fromMinute == Minute(22 * 60 + 1), "a failed user write leaves applied, so the next tick is no drift")
  check(hw.writes == [1, 8], "22:02 is still 45 + 15*1/424 = 45, so nothing is written")

  hw.writeWorks = false
  hw.now = 4 * 60
  let beforeFailedTick = hw.writes
  ramp.tick()
  check(hw.writes == beforeFailedTick, "a failed tick write records nothing")
  hw.writeWorks = true
  hw.now = 4 * 60 + 1
  ramp.tick()
  check(ramp.phase.glide?.fromMinute == Minute(22 * 60 + 1), "a failed tick write does not drift-retarget")
  check(hw.writes == [1, 8, 57], "the tick after a failed write glides on: 45 + 15*360/424 = 57")

  hw.current = 80
  hw.now = 4 * 60 + 2
  ramp.tick()
  check(ramp.settings.max == Warmth(80) && files.readMax() == 80, "a manual warmth above max raises max")
  check(ramp.phase.glide?.toMinute == Minute(4 * 60 + 2), "drift to max holds at max")
  let held = ramp.statusWire()
  check(held?.state == "holding" && held?.full == 5 * 60 + 5, "holding status keeps the evening's 5:05")

  hw.enabled = false
  hw.current = 0
  hw.now = 8 * 60
  ramp.tick()
  check(ramp.phase == .idle, "leaving the window clears the glide")
  try? FileManager.default.removeItem(at: files.fullURL)
  notices = []
  check(ramp.setFullAt(7 * 60 + 30) == .refusedOutsideSchedule, "7:30 at 8:00 is outside 21:00-7:00 and refused")
  check(files.readFullAt() == nil && ramp.settings.fullAtClock == nil, "a refused Full at writes no file")
  check(notices == [.outsideSchedule], "a refused Full at says why")
  check(ramp.setFullAt(23 * 60) == .saved && files.readFullAt() == 23 * 60, "23:00 at 8:00 is inside the schedule and saved")
  check(ramp.setFullAt(20 * 60) == .early && files.readFullAt() == 20 * 60, "20:00 at 8:00 comes before turn-on: early glide")
  if case .early = ramp.phase {} else { check(false, "Full at before turn-on is an early phase") }
  hw.mode = .off
  check(ramp.setFullAt(22 * 60) == .needsCustomSchedule && files.readFullAt() == 20 * 60, "Full at needs an active schedule")
  hw.mode = .sunsetToSunrise
  check(ramp.setFullAt(22 * 60) == .saved && files.readFullAt() == 22 * 60, "Full at saves on Sunset to Sunrise schedule")
  ramp.tick()
  hw.mode = .custom
  hw.now = 8 * 60
  hw.enabled = true
  hw.current = 80
  let writesBeforeSocketMax = hw.writes
  check(ramp.setMaxFromCommand(40) == .saved && files.readMax() == 40, "socket max outside the window saves")
  check(hw.current == 80 && hw.writes == writesBeforeSocketMax, "socket max outside the window leaves strength alone")
  hw.mode = .off
  let writesBeforeSocketRamp = hw.writes
  check(ramp.setFullAtFromCommand(10 * 60) == .saved && files.readFullAt() == 10 * 60, "socket ramp saves Full at when Off")
  check(hw.writes == writesBeforeSocketRamp, "socket ramp when Off leaves strength alone")
  hw.mode = .custom
  hw.isLicensed = false
  check(ramp.setFullAt(22 * 60) == .locked && ramp.setMax(30) == .locked, "an unlicensed ramp changes nothing")
  check(ramp.setMaxFromCommand(30) == .locked && ramp.setFullAtFromCommand(22 * 60) == .locked, "socket max and ramp stay locked when unlicensed")

  // Early-ramp manual adjustments: turning off cancels .early; raising/setting retargets it.
  do {
    let earlyHW = FakeHardware()
    earlyHW.mode = .custom
    earlyHW.start = 22 * 60
    earlyHW.end = 7 * 60
    earlyHW.now = 19 * 60
    earlyHW.current = 10
    earlyHW.enabled = true
    let earlyRamp = RampEngine(hardware: earlyHW, files: files, notify: { _ in })
    check(earlyRamp.setMax(60) == .saved, "early test sets max 60")
    check(earlyRamp.setFullAt(20 * 60) == .early, "Full at ahead of turn-on starts early ramp")
    check(earlyRamp.applyWarmth(Warmth(0)!), "turning off during early ramp succeeds")
    check(earlyRamp.phase == .idle, "turning off during early ramp clears phase to idle")
    earlyHW.now = 19 * 60 + 1
    let writesAfterOff = earlyHW.writes
    earlyRamp.tick()
    check(!earlyHW.enabled && earlyHW.writes == writesAfterOff, "tick after off during early ramp does not re-enable Night Shift")

    earlyHW.now = 19 * 60
    earlyHW.enabled = true
    earlyHW.current = 10
    check(earlyRamp.setFullAt(20 * 60) == .early, "re-entering early ramp succeeds")
    check(earlyRamp.applyWarmth(Warmth(40)!), "manual warmth during early ramp succeeds")
    earlyHW.now = 19 * 60 + 1
    earlyRamp.tick()
    check((earlyHW.current ?? 0) >= 40, "tick after manual warmth during early ramp does not overwrite with lower stale value")

    // External Night Shift disable during .early must suspend instead of turning it back on.
    earlyHW.now = 19 * 60
    earlyHW.enabled = true
    earlyHW.current = 10
    check(earlyRamp.setFullAt(20 * 60) == .early, "re-entering early ramp for external-off test succeeds")
    earlyHW.enabled = false
    earlyHW.now = 19 * 60 + 1
    let writesBeforeExternalOff = earlyHW.writes
    earlyRamp.tick()
    check(earlyRamp.phase == .suspended && !earlyHW.enabled && earlyHW.writes == writesBeforeExternalOff, "external disable during early ramp suspends without rewriting")

    // Early ramp started while Night Shift is off turns Night Shift on and survives the next tick.
    earlyHW.now = 19 * 60
    earlyHW.enabled = false
    earlyHW.current = 0
    check(earlyRamp.setFullAt(20 * 60) == .early, "early ramp when Night Shift is off returns .early")
    check(earlyHW.enabled, "early ramp when Night Shift is off turns Night Shift on")
    earlyHW.now = 19 * 60 + 1
    earlyRamp.tick()
    if case .early = earlyRamp.phase {} else { check(false, "early ramp survives the next 60s tick") }

    // Clock/wake change during active early ramp keeps .early alive.
    earlyRamp.handleClockOrWakeChange()
    if case .early = earlyRamp.phase {} else { check(false, "wake during active early ramp preserves .early") }

    // Clock/wake change inside window preserves tonight.fullAt and retargets from current warmth.
    earlyHW.now = 23 * 60
    earlyHW.enabled = true
    earlyHW.current = 45
    check(earlyRamp.setFullAt(2 * 60) == .retargeted, "setFullAt inside window for wake test")
    earlyRamp.handleClockOrWakeChange()
    check(earlyRamp.phase.glide?.toMinute == Minute(2 * 60), "wake inside window preserves fullAt")
    check(earlyRamp.phase.glide?.fromValue == 45, "wake inside window retargets from current warmth")

    // Moving Full at from an early time back into the Custom schedule window clears .early.
    earlyHW.now = 19 * 60
    earlyHW.enabled = true
    earlyHW.current = 10
    check(earlyRamp.setFullAt(20 * 60) == .early, "start early ramp before moving fullAt inside window")
    earlyHW.now = 19 * 60 + 30
    check(earlyRamp.setFullAt(23 * 60) == .saved, "moving fullAt into window returns .saved")
    check(earlyRamp.phase == .idle, "moving fullAt into window clears .early phase")
    let writesAfterCancel = earlyHW.writes
    earlyHW.now = 19 * 60 + 31
    earlyRamp.tick()
    check(earlyHW.writes == writesAfterCancel, "tick after cancelling early ramp does not write to hardware")

    // Lowering Max during .early retargets the early glide instead of dropping warmth backwards.
    earlyHW.now = 19 * 60
    earlyHW.enabled = true
    earlyHW.current = 40
    check(earlyRamp.setMax(60) == .saved, "early setMax test resets max to 60")
    check(earlyRamp.setFullAt(20 * 60) == .early, "start early ramp for setMax test")
    earlyHW.now = 19 * 60 + 30
    check(earlyRamp.setMax(30) == .retargeted, "lowering max during early ramp returns .retargeted")
    earlyHW.now = 19 * 60 + 31
    earlyRamp.tick()
    check((earlyHW.current ?? 0) >= 30, "tick after lowering max during early ramp does not drop below new max")

    // Waking after fullAtClock but before window.start keeps .early holding at max instead of dropping to 1% at turn-on.
    earlyHW.now = 19 * 60
    earlyHW.enabled = true
    earlyHW.current = 40
    check(earlyRamp.setMax(60) == .retargeted, "wake after fullAt resets max to 60")
    check(earlyRamp.setFullAt(20 * 60) == .early, "start early ramp for wake-after-fullAt test")
    earlyHW.now = 21 * 60 + 15
    earlyRamp.handleClockOrWakeChange()
    if case .early = earlyRamp.phase {} else { check(false, "wake after fullAt before window.start preserves .early") }
    earlyHW.now = 22 * 60
    earlyRamp.tick()
    check((earlyHW.current ?? 0) >= 60, "window.start after wake-after-fullAt holds at max instead of dropping to 1%")
  }

  // Unset max still arms to 1% before window.start, but window.start adopts pre-arm strength (or unsetMax 50), not 1%.
  let unsetDir = FileManager.default.temporaryDirectory.appendingPathComponent("warmth-unset-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: unsetDir) }
  let unsetFiles = MenuFiles(
    maxURL: unsetDir.appendingPathComponent("max"),
    fullURL: unsetDir.appendingPathComponent("full"),
    sectionsURL: unsetDir.appendingPathComponent("sections")
  )
  let unsetHW = FakeHardware()
  unsetHW.mode = .custom
  unsetHW.start = 22 * 60
  unsetHW.end = 6 * 60
  unsetHW.enabled = false
  unsetHW.current = 60
  unsetHW.now = 21 * 60 + 59
  let unsetRamp = RampEngine(hardware: unsetHW, files: unsetFiles, notify: { _ in })
  unsetRamp.tick()
  check(unsetHW.arms == 1 && unsetHW.current == 1 && unsetFiles.readMax() == nil, "unset max still arms 1% before window.start without saving max")
  unsetHW.now = 22 * 60
  unsetHW.enabled = true
  unsetRamp.tick()
  check(unsetFiles.readMax() == 60, "window.start adopts pre-arm 60% instead of armed 1%")

  // Pre-arm strength of 0% falls back to unsetMax (50%), not armed 1%.
  let zeroDir = FileManager.default.temporaryDirectory.appendingPathComponent("warmth-zero-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: zeroDir) }
  let zeroFiles = MenuFiles(
    maxURL: zeroDir.appendingPathComponent("max"),
    fullURL: zeroDir.appendingPathComponent("full"),
    sectionsURL: zeroDir.appendingPathComponent("sections")
  )
  let zeroHW = FakeHardware()
  zeroHW.mode = .custom
  zeroHW.start = 22 * 60
  zeroHW.end = 6 * 60
  zeroHW.enabled = false
  zeroHW.current = 0
  zeroHW.now = 21 * 60 + 59
  let zeroRamp = RampEngine(hardware: zeroHW, files: zeroFiles, notify: { _ in })
  zeroRamp.tick()
  check(zeroHW.arms == 1 && zeroHW.current == 1 && zeroFiles.readMax() == nil, "unset max with 0% pre-arm still arms 1%")
  zeroHW.now = 22 * 60
  zeroHW.enabled = true
  zeroRamp.tick()
  check(zeroFiles.readMax() == 50, "window.start with 0% pre-arm adopts unsetMax 50 instead of armed 1%")
}

check(updateNotice(local: "0.3.0", remoteTag: "v0.3.0") == "You're up to date.", "the same release is current")
check(updateNotice(local: "0.3.0", remoteTag: "0.3") == "You're up to date.", "0.3 and 0.3.0 are the same release")
check(updateNotice(local: "0.3.0", remoteTag: "v0.4.0") == "Version 0.4.0 is available.", "a newer tag is available")
check(updateNotice(local: "0.3.0", remoteTag: "0.3.1") == "Version 0.3.1 is available.", "a newer patch is available")
check(updateNotice(local: "0.3.0", remoteTag: " ") == "Couldn't check for updates.", "a blank tag is not a release")
check(updateNotice(local: "0.3.0", remoteTag: "v0.4.0;id") == "Couldn't check for updates.", "a tag with a second command is not a release")
check(updateNotice(local: "0.3.0", remoteTag: "0.4.0\nid") == "Couldn't check for updates.", "a tag with a newline is not a release")
check(updateNotice(local: "0.4.0-alpha.1", remoteTag: "v0.4.0-alpha.1") == "You're up to date.", "the alpha build matches its own tag")
check(updateNotice(local: "0.4.0-alpha.1", remoteTag: "v0.4.0-alpha.2") == "Version 0.4.0-alpha.2 is available.", "a later alpha is newer")
check(updateNotice(local: "0.4.0-alpha.1", remoteTag: "v0.4.0-Alpha.2") == "Version 0.4.0-Alpha.2 is available.", "case-mismatch pre-release still compares later identifiers")
check(updateNotice(local: "0.4.0-alpha.1", remoteTag: "v0.4.0") == "Version 0.4.0 is available.", "the release is newer than its alpha")
check(updateNotice(local: "0.4.0", remoteTag: "v0.4.0-alpha.2") == "You're up to date.", "an alpha is not newer than its release")
check(trustedUpdateNotice("You're up to date.") == "You're up to date.", "the current-release sentence can be shown again")
check(trustedUpdateNotice("No release published.") == "No release published.", "the empty-release sentence can be shown again")
check(trustedUpdateNotice("Version 0.4.0 is available.") == "Version 0.4.0 is available.", "a version sentence can be shown again")
check(trustedUpdateNotice("Version 0.4.0-alpha.1 is available.") == "Version 0.4.0-alpha.1 is available.", "an alpha sentence can be shown again")
check(trustedUpdateNotice("Version 0.4.0;id is available.") == nil, "a saved update line cannot carry a second command")

check(statusWireLine(now: 40, max: -1, state: "idle", full: -1) == "40 -1 idle -1", "unset max is -1 on the wire")
check(statusWireState(enabled: false, phase: .idle, now: Minute(0)) == "off", "disabled Night Shift is off on the wire")
check(statusWireState(enabled: true, phase: .idle, now: Minute(0)) == "idle", "enabled with no glide is idle")
check(scheduleWireName(.sunsetToSunrise) == "sunset" && scheduleMode(wire: "sunset") == .sunsetToSunrise, "sunset is the schedule wire word")
check(onOffWire("on") == true && onOffWire("no") == nil && onOffReply(false) == "off", "on/off wire words")
check(parseCommandNumber("60", lo: 1, hi: 100) == 60 && parseCommandNumber("101", lo: 1, hi: 100) == nil, "command numbers match parseNumber")

let current = UpdateLine.notice("You're up to date.")
check(updateLineWhileFetching(manual: false, standing: .notCheckedYet) == .checking, "a first automatic check says Checking")
check(updateLineWhileFetching(manual: false, standing: current) == current, "an automatic recheck keeps the saved result on screen")
check(updateLineWhileFetching(manual: true, standing: current) == .checking, "Check Now says Checking")
let failedAuto = updateLineAfterFetch(manual: false, standing: .notCheckedYet, notice: nil)
check(failedAuto == .notCheckedYet && updateLineText(failedAuto) == "Not checked yet.", "a failed first check restores Not checked yet")
let failedManual = updateLineAfterFetch(manual: true, standing: current, notice: nil)
check(failedManual == .notice("Couldn't check for updates.") && updateLineText(failedManual) == "Couldn't check for updates.", "Check Now says when the fetch fails")
let fetched = updateLineAfterFetch(manual: false, standing: .notCheckedYet, notice: "Version 0.4.0 is available.")
check(fetched == .notice("Version 0.4.0 is available."), "a finished check shows the release line")

let endsOn = "Jan 1, 2027"
let quiet = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, held: nil)
check(quiet == .notActive && licenseLineText(quiet) == "Not active" && licenseLineTone(quiet) == .secondary, "an unlicensed Mac with nothing in flight reads Not active")
let waiting = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, held: .waitingForCheckout)
check(waiting == .waitingForCheckout && licenseLineText(waiting) == "Waiting for checkout…", "checkout waiting survives a refresh while unlicensed")
let licensedLine = licenseLineToShow(licensed: true, until: endsOn, renewingSoon: false, held: .waitingForCheckout)
check(licensedLine == .activeThrough(endsOn) && licenseLineText(licensedLine) == "Active through \(endsOn)" && licenseLineTone(licensedLine) == .green, "a license replaces checkout waiting")
let ending = licenseLineToShow(licensed: true, until: endsOn, renewingSoon: true, held: nil)
check(ending == .ends(endsOn) && licenseLineText(ending) == "Ends \(endsOn)" && licenseLineTone(ending) == .orange, "a license renewing soon reads Ends")
let undated = licenseLineToShow(licensed: true, until: nil, renewingSoon: true, held: nil)
check(undated == .active && licenseLineText(undated) == "Active" && licenseLineTone(undated) == .green, "a license with no day reads Active")
let server = LicenseLine.notice("could not reach the license server", .orange)
let afterFailure = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, held: nil)
check(afterFailure == .notActive, "a failed purchase clears checkout waiting before refresh")
check(licenseLineText(server) == "could not reach the license server" && licenseLineTone(server) == .orange, "the purchase error is the line painted after that refresh")
check(licenseLineToShow(licensed: false, until: nil, renewingSoon: false, held: server) == .notActive, "the next refresh restores Not active")
let seat = LicenseLine.notice("Use this code on the other Mac.", .secondary)
check(licenseLineText(seat) == "Use this code on the other Mac." && licenseLineTone(seat) == .secondary, "a seat code tells the user to use it on the other Mac")
let freeMacs = otherMacsShown(licensed: false)
check(!freeMacs.addAnother, "a free Mac does not show Other Macs")
let activeMac = otherMacsShown(licensed: true)
check(activeMac.addAnother, "an active token can add a Mac")

let trialFull = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, trialDaysLeft: 14, held: nil)
check(trialFull == .trial(14) && licenseLineText(trialFull) == "Free trial · 14 days left" && licenseLineTone(trialFull) == .green, "a 14-day trial shows green days left")
let trialSoon = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, trialDaysLeft: 3, held: nil)
check(trialSoon == .trial(3) && licenseLineText(trialSoon) == "Trial ends in 3 days" && licenseLineTone(trialSoon) == .orange, "a 3-day trial warns in orange")
let trialLast = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, trialDaysLeft: 1, held: nil)
check(trialLast == .trial(1) && licenseLineText(trialLast) == "Free trial · 1 day left" && licenseLineTone(trialLast) == .orange, "a 1-day trial uses singular day")
let trialWaiting = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, trialDaysLeft: 10, held: .waitingForCheckout)
check(trialWaiting == .waitingForCheckout, "waiting for checkout overrides trial line while unlicensed")
let trialDone = licenseLineToShow(licensed: false, until: nil, renewingSoon: false, trialDaysLeft: 0, trialEnded: true, held: nil)
check(trialDone == .trialEnded && licenseLineText(trialDone) == "Trial ended" && licenseLineTone(trialDone) == .secondary, "an ended trial reads Trial ended")
let paidOverTrial = licenseLineToShow(licensed: true, until: endsOn, renewingSoon: false, trialDaysLeft: 10, held: nil)
check(paidOverTrial == .activeThrough(endsOn), "a paid license overrides an active trial")

rampTests()

do {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("ramp-group1-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let files = MenuFiles(
    maxURL: root.appendingPathComponent("max"),
    fullURL: root.appendingPathComponent("full"),
    sectionsURL: root.appendingPathComponent("sections")
  )

  let hw = FakeHardware()
  hw.mode = .custom
  hw.start = 22 * 60
  hw.end = 7 * 60
  hw.enabled = true
  hw.current = 40
  hw.now = 23 * 60
  let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
  check(engine.setFullAt(15 * 60) == .refusedOutsideSchedule, "setFullAt inside window refuses out-of-schedule time")
  check(files.readFullAt() == nil, "refused out-of-schedule time is not saved")
  check(engine.setFullAt(1 * 60) == .retargeted, "setFullAt inside window retargets valid future time when enabled")
  hw.enabled = false
  check(engine.setFullAt(2 * 60) == .saved, "setFullAt inside window saves without entering early when disabled")

  // Armed state clears across days so Night 2 arms again.
  let hw2 = FakeHardware()
  hw2.mode = .custom
  hw2.start = 22 * 60
  hw2.end = 7 * 60
  hw2.enabled = false
  hw2.current = 0
  hw2.now = 21 * 60 + 58
  let engine2 = RampEngine(hardware: hw2, files: files, notify: { _ in })
  engine2.tick()
  check(hw2.arms == 1, "night 1 arms at 21:58")
  hw2.now = 21 * 60 + 59
  engine2.tick()
  check(hw2.arms == 1, "does not re-arm on same night at 21:59")
  hw2.now = 22 * 60
  hw2.enabled = true
  engine2.tick()
  hw2.now = 7 * 60
  hw2.enabled = false
  engine2.tick()
  hw2.now = 21 * 60 + 58
  engine2.tick()
  check(hw2.arms == 2, "night 2 arms again at 21:58")

  // DST fall-back: clock moves from 01:30 back to 01:00 during a glide.
  let dstRoot = root.appendingPathComponent("dst", isDirectory: true)
  let dstFiles = MenuFiles(
    maxURL: dstRoot.appendingPathComponent("max"),
    fullURL: dstRoot.appendingPathComponent("full"),
    sectionsURL: dstRoot.appendingPathComponent("sections")
  )
  let hw3 = FakeHardware()
  hw3.mode = .custom
  hw3.start = 22 * 60
  hw3.end = 7 * 60
  hw3.enabled = true
  hw3.current = 40
  hw3.now = 1 * 60 + 30
  let engine3 = RampEngine(hardware: hw3, files: dstFiles, notify: { _ in })
  engine3.tick()
  check(engine3.setMax(80) == .retargeted, "DST fall-back setMax(80) retargets active glide")
  check(engine3.setFullAt(3 * 60) == .retargeted, "DST fall-back setFullAt(03:00) retargets active glide")
  hw3.now = 1 * 60
  engine3.tick()
  check(hw3.current == 40, "DST fall-back does not jump warmth to max")

  // Mid-evening schedule edit retargets smoothly instead of jumping onto the linear curve.
  let editRoot = root.appendingPathComponent("edit-schedule", isDirectory: true)
  let editFiles = MenuFiles(
    maxURL: editRoot.appendingPathComponent("max"),
    fullURL: editRoot.appendingPathComponent("full"),
    sectionsURL: editRoot.appendingPathComponent("sections")
  )
  let hw4 = FakeHardware()
  hw4.mode = .custom
  hw4.start = 22 * 60
  hw4.end = 7 * 60
  hw4.enabled = true
  hw4.current = 50
  hw4.now = 23 * 60 + 30
  let engine4 = RampEngine(hardware: hw4, files: editFiles, notify: { _ in })
  check(engine4.setMax(80) == .retargeted, "mid-evening schedule edit setup sets max 80")
  hw4.current = 50
  hw4.start = 21 * 60
  engine4.tick()
  check(hw4.current == 50, "mid-evening schedule edit retargets from current warmth without jumping")

  // Wake during pre-start arm window preserves preArmStrength when max is unset.
  let wakeRoot = root.appendingPathComponent("wake-arm", isDirectory: true)
  let wakeFiles = MenuFiles(
    maxURL: wakeRoot.appendingPathComponent("max"),
    fullURL: wakeRoot.appendingPathComponent("full"),
    sectionsURL: wakeRoot.appendingPathComponent("sections")
  )
  let hw5 = FakeHardware()
  hw5.mode = .custom
  hw5.start = 22 * 60
  hw5.end = 7 * 60
  hw5.enabled = false
  hw5.current = 60
  hw5.now = 21 * 60 + 58
  let engine5 = RampEngine(hardware: hw5, files: wakeFiles, notify: { _ in })
  engine5.tick()
  check(hw5.arms == 1, "wake-arm test arms at 21:58")
  hw5.now = 21 * 60 + 59
  engine5.handleClockOrWakeChange()
  engine5.tick()
  check(hw5.arms == 1, "wake during pre-start arm window does not re-arm")
  hw5.now = 22 * 60
  hw5.enabled = true
  engine5.tick()
  check(wakeFiles.readMax() == 60, "wake during pre-start arm window preserves preArmStrength")

  // Resuming from .suspended above saved max raises max instead of gliding down.
  let suspRoot = root.appendingPathComponent("suspended-raise", isDirectory: true)
  let suspFiles = MenuFiles(
    maxURL: suspRoot.appendingPathComponent("max"),
    fullURL: suspRoot.appendingPathComponent("full"),
    sectionsURL: suspRoot.appendingPathComponent("sections")
  )
  let hw6 = FakeHardware()
  hw6.mode = .custom
  hw6.start = 22 * 60
  hw6.end = 7 * 60
  hw6.enabled = true
  hw6.current = 40
  hw6.now = 23 * 60
  let engine6 = RampEngine(hardware: hw6, files: suspFiles, notify: { _ in })
  check(engine6.setMax(50) == .retargeted, "suspended test sets max 50")
  hw6.enabled = false
  engine6.tick()
  hw6.enabled = true
  hw6.current = 75
  engine6.tick()
  check(suspFiles.readMax() == 75, "resuming from suspended above max raises max")
  hw6.mode = .off
  check(engine6.statusWire()?.state == "idle", "statusWire reports idle immediately when schedule leaves custom")

  // Notification banner formatting.
  let outsideMsg = rampNoticeMessage(.outsideSchedule)
  check(outsideMsg.identifier == "warmth.ramp.error" && outsideMsg.body.contains("schedule"), "outsideSchedule notice formats cleanly")
  let saveMsg = rampNoticeMessage(.couldNotSaveTime)
  check(saveMsg.identifier == "warmth.ramp.error" && !saveMsg.body.isEmpty, "couldNotSaveTime notice formats cleanly")
  let progressMsg = rampNoticeMessage(.progress(40, max: 80, reaching: Minute(22 * 60)!))
  check(progressMsg.identifier == "warmth.ramp.progress" && progressMsg.body.contains("40%") && progressMsg.body.contains("80%"), "progress notice includes current and max warmth")
  let doneMsg = rampNoticeMessage(.progress(80, max: 80, reaching: nil))
  check(doneMsg.identifier == "warmth.ramp.progress" && doneMsg.body == "Evening ramp reached 80%.", "completed progress notice formats cleanly")
}

// Batch 1 regression tests.
do {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("ramp-batch1-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }

  func makeFiles(_ name: String) -> MenuFiles {
    let dir = root.appendingPathComponent(name, isDirectory: true)
    return MenuFiles(
      maxURL: dir.appendingPathComponent("max"),
      fullURL: dir.appendingPathComponent("full"),
      sectionsURL: dir.appendingPathComponent("sections")
    )
  }

  // 1a. Fresh RampEngine early ramp survives the next 60s tick.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 10
    hw.now = 19 * 60
    let files = makeFiles("early-fresh")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    check(engine.setFullAt(20 * 60) == .early, "fresh engine setFullAt ahead returns .early")
    hw.now = 19 * 60 + 1
    engine.tick()
    if case .early = engine.phase {} else { check(false, "fresh early ramp survives 60s tick") }
  }

  // 1b. Switching .off -> .custom then setting early Full at survives the next tick.
  do {
    let hw = FakeHardware()
    hw.mode = .off
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 10
    hw.now = 19 * 60
    let files = makeFiles("early-switch")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    engine.tick()
    hw.mode = .custom
    check(engine.setFullAt(20 * 60) == .early, "off->custom setFullAt ahead returns .early")
    hw.now = 19 * 60 + 1
    engine.tick()
    if case .early = engine.phase {} else { check(false, "off->custom early ramp survives 60s tick") }
  }

  // 1c. Editing Custom start hour then setting early Full at survives the next tick.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 10
    hw.now = 19 * 60
    let files = makeFiles("early-edit")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    engine.tick()
    hw.start = 21 * 60 + 30
    check(engine.setFullAt(20 * 60) == .early, "edited schedule setFullAt ahead returns .early")
    hw.now = 19 * 60 + 2
    engine.tick()
    if case .early = engine.phase {} else { check(false, "edited schedule early ramp survives 60s tick") }
  }

  // 2a. Sub-second turn-on race (tick before enabled=true) does not poison unset max to 1%.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = false
    hw.current = 60
    hw.now = 21 * 60 + 58
    let files = makeFiles("arm-race-tick")
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    engine.tick()
    check(hw.arms == 1 && hw.current == 1, "arm-race-tick arms to 1% at 21:58")
    hw.now = 22 * 60
    hw.enabled = false
    engine.tick()
    check(engine.phase == .suspended, "arm-race-tick suspends when still disabled at 22:00")
    hw.now = 22 * 60 + 1
    hw.enabled = true
    engine.tick()
    check(files.readMax() == 60, "arm-race-tick adopts preArmStrength 60 instead of armed 1%")
  }

  // 2b. handleClockOrWakeChange at turn-on before tick does not poison unset max to 1%.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = false
    hw.current = 60
    hw.now = 21 * 60 + 58
    let files = makeFiles("arm-race-wake")
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    engine.tick()
    hw.now = 22 * 60
    hw.enabled = true
    engine.handleClockOrWakeChange()
    engine.tick()
    check(files.readMax() == 60, "arm-race-wake adopts preArmStrength 60 instead of armed 1%")
  }

  // 3a. Early ramp from Night Shift OFF with retained strength 60% seeds at 1% (no blast).
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = false
    hw.current = 60
    hw.now = 19 * 60
    let files = makeFiles("early-off-retained")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    check(engine.setFullAt(20 * 60) == .early, "early-off-retained returns .early")
    check(hw.enabled && hw.current == 1, "early-off-retained turns on at 1% instead of blasting 60%")
    check(engine.phase.glide?.toMinute == Minute(20 * 60), "early-off-retained glides to 20:00")
  }

  // 3b. Early ramp from Night Shift OFF with current 0 and unset max adopts unsetMax 50.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = false
    hw.current = 0
    hw.now = 19 * 60
    let files = makeFiles("early-off-zero")
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    check(engine.setFullAt(20 * 60) == .early, "early-off-zero returns .early")
    check(files.readMax() == 50 && hw.enabled && hw.current == 1, "early-off-zero adopts 50 and seeds at 1%")
  }

  // 3c. Inside-window future setFullAt with unset max adopts current strength 70.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 70
    hw.now = 23 * 60
    let files = makeFiles("in-window-unset-full")
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    check(engine.setFullAt(2 * 60) == .retargeted, "inside-window setFullAt with unset max retargets")
    check(files.readMax() == 70, "inside-window setFullAt adopts current 70 instead of gliding down to 50")
  }

  // 3d. Inside-window tick with unset max, enabled=true, current=0 adopts unsetMax 50.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 0
    hw.now = 22 * 60 + 5
    let files = makeFiles("in-window-unset-zero")
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    engine.tick()
    check(files.readMax() == 50, "inside-window tick with unset max and current=0 adopts 50")
  }

  // 4a. Unlicensed handleClockOrWakeChange does not write hardware or post notices.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 30
    hw.now = 23 * 60
    hw.isLicensed = false
    var notices: [RampNotice] = []
    let files = makeFiles("wake-unlicensed")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { notices.append($0) })
    engine.handleClockOrWakeChange()
    check(notices.isEmpty && hw.writes.isEmpty, "unlicensed wake inside window posts no notices or writes")

    hw.isLicensed = true
    hw.now = 19 * 60
    _ = engine.setFullAt(20 * 60)
    notices.removeAll()
    hw.writes.removeAll()
    hw.isLicensed = false
    hw.now = 21 * 60
    engine.handleClockOrWakeChange()
    check(notices.isEmpty && hw.writes.isEmpty && engine.phase == .idle, "unlicensed wake after early clears without writing or notifying")
  }

  // 4b. Repeated wakes inside window do not spam duplicate progress notices.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 60
    hw.now = 23 * 60
    var notices: [RampNotice] = []
    let files = makeFiles("wake-no-spam")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { notices.append($0) })
    engine.tick()
    let afterFirst = notices.count
    engine.handleClockOrWakeChange()
    engine.tick()
    engine.handleClockOrWakeChange()
    engine.tick()
    check(notices.count == afterFirst, "repeated wakes while holding at max post no duplicate notices")
  }

  // 5a. Autumn DST fall-back during a normal beginEvening glide does not drop warmth backwards.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 1
    hw.now = 1 * 60 + 59
    var notices: [RampNotice] = []
    let files = makeFiles("dst-autumn")
    _ = files.writeMax(80)
    _ = files.writeFullAt(3 * 60)
    let engine = RampEngine(hardware: hw, files: files, notify: { notices.append($0) })
    engine.tick()
    let beforeFallback = hw.current ?? 0
    check(beforeFallback == 63, "autumn DST setup reaches 63% at 01:59")
    let noticesBefore = notices.count
    hw.now = 1 * 60
    engine.tick()
    check(hw.current == 63, "autumn DST fall-back to 01:00 does not drop warmth from 63% to 48%")
    check(notices.count == noticesBefore, "autumn DST fall-back does not post duplicate notices")
  }

  // 5b. CLI setMaxFromCommand during .early retargets cleanly.
  do {
    let hw = FakeHardware()
    hw.mode = .custom
    hw.start = 22 * 60
    hw.end = 7 * 60
    hw.enabled = true
    hw.current = 45
    hw.now = 19 * 60
    let files = makeFiles("cli-max-early")
    _ = files.writeMax(60)
    let engine = RampEngine(hardware: hw, files: files, notify: { _ in })
    check(engine.setFullAt(20 * 60) == .early, "cli-max-early enters .early")
    hw.now = 19 * 60 + 30
    let writesBefore = hw.writes
    check(engine.setMaxFromCommand(30) == .retargeted, "setMaxFromCommand during .early returns .retargeted")
    check(hw.writes == writesBefore, "setMaxFromCommand during .early retargets without immediate write")
    hw.now = 19 * 60 + 31
    engine.tick()
    check((hw.current ?? 0) >= 30, "setMaxFromCommand during .early does not drop below new max")
  }

  // 6. DST-free pickerDate / pickerMinute round-trip across all 1440 minutes.
  do {
    check(pickerCalendar().timeZone == .gmt, "pickerCalendar uses GMT")
    var allOK = true
    for m in 0..<1440 {
      guard let d = pickerDate(minute: m), pickerMinute(of: d) == m else {
        allOK = false
        break
      }
    }
    check(allOK, "pickerDate/pickerMinute round-trips all 1440 minutes including 02:00-02:59")
  }

  // 7. Batch 3: CRLF savedNumber, empty update notice rejection, and post-upgrade stale update resolution.
  check(savedNumber(in: Data("40\r\n".utf8), lo: 1, hi: 100) == 40, "savedNumber accepts CRLF line endings")
  check(savedNumber(in: Data("  99 \r\n".utf8), lo: 1, hi: 100) == 99, "savedNumber trims spaces and CRLF")
  check(trustedUpdateNotice("Version is available.") == nil, "trustedUpdateNotice rejects overlapping empty version")
  check(trustedUpdateNotice("Version  is available.") == nil, "trustedUpdateNotice rejects blank version")
  check(
    resolvedSavedUpdateNotice("Version 0.5.0 is available.", localVersion: "0.5.0") == "You're up to date.",
    "cached update notice clears once upgraded to that version"
  )
  check(
    resolvedSavedUpdateNotice("Version 0.5.0 is available.", localVersion: "0.5.1") == "You're up to date.",
    "cached update notice clears once running a newer version"
  )
  check(
    resolvedSavedUpdateNotice("Version 0.5.0 is available.", localVersion: "0.4.0-alpha.1") == "Version 0.5.0 is available.",
    "cached update notice stays shown when local version is older"
  )

  // 8. Diagnostics report formatting (licensed custom schedule + unlicensed unavailable fallback).
  do {
    let customSnapshot = MenuSnapshot(
      warmth: .on(Warmth(42)!),
      schedule: .custom,
      customHours: CustomHours(from: 22 * 60, to: 7 * 60),
      darkModeOn: true,
      trueTone: false,
      rampLicensed: true,
      maxPercent: 65,
      fullAtMinute: 23 * 60,
      collapsed: [],
      showWarmthInBar: true
    )
    let report = formatDiagnosticsReport(
      DiagnosticsInput(
        appVersion: "Version 1.0.0 (1)",
        osVersion: "Version 15.4",
        arch: "arm64",
        installID: "11111111-1111-4111-8111-111111111111",
        licenseStatus: "paid (lifetime)",
        serverOrigin: "https://warmth-license-production.up.railway.app",
        snapshot: customSnapshot,
        frameworks: "CBBlueLightClient: ok\nCBTrueToneClient: ok\nSkyLight: ok"
      )
    )
    check(report.contains("Warmth: Version 1.0.0 (1)\n"), "diagnostics includes app version")
    check(report.contains("macOS: Version 15.4 (arm64)\n"), "diagnostics includes macOS version and arch")
    check(report.contains("Install ID: 11111111-1111-4111-8111-111111111111\n"), "diagnostics includes install ID")
    check(report.contains("License: paid (lifetime)\n"), "diagnostics includes license status")
    check(report.contains("Server: https://warmth-license-production.up.railway.app\n"), "diagnostics includes server")
    check(report.contains("Display warmth: 42%\n"), "diagnostics includes display warmth")
    check(report.contains("Schedule: Custom ("), "diagnostics includes custom schedule hours")
    check(report.contains("Ramp Max: 65%\n"), "diagnostics includes ramp max")
    check(report.contains("Dark mode: on\n"), "diagnostics includes dark mode")
    check(report.contains("True Tone: off\n"), "diagnostics includes True Tone")
    check(report.contains("CBBlueLightClient: ok\n"), "diagnostics includes framework checks")

    let fallback = formatDiagnosticsReport(
      DiagnosticsInput(
        appVersion: "Development build",
        osVersion: "Version 15.0",
        arch: "arm64",
        installID: nil,
        licenseStatus: "unlicensed",
        serverOrigin: nil,
        snapshot: .unavailable,
        frameworks: ""
      )
    )
    check(fallback.contains("Install ID: not set\n"), "diagnostics reports missing install ID without fabricating one")
    check(fallback.contains("Server: not configured\n"), "diagnostics reports missing server origin")
    check(fallback.contains("Display warmth: unavailable\n"), "diagnostics reports unavailable warmth")
    check(fallback.contains("Schedule: Off\n"), "diagnostics reports Off schedule")
    check(fallback.contains("Ramp Max: —\n"), "diagnostics reports unset ramp max")
    check(fallback.contains("Full at: —\n"), "diagnostics reports unset full at")
    check(fallback.contains("True Tone: unavailable\n"), "diagnostics reports unavailable True Tone")
  }

  do {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("warmth-cli-installer-test-\(UUID().uuidString)")
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    func makeExecutable(_ url: URL) {
      try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try! "#!/bin/sh\necho ok\n".write(to: url, atomically: true, encoding: .utf8)
      try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    // 1. Missing bundled binary returns .bundledMissing and install() fails.
    do {
      let home = root.appendingPathComponent("case1-home").path
      let sys = root.appendingPathComponent("case1-sys").path
      let missing = root.appendingPathComponent("case1-missing/warmth").path
      let installer = CLIInstaller(bundledPath: missing, homeDirectory: home, pathEnv: sys, systemBinDir: sys)
      check(installer.status() == .bundledMissing, "missing bundled binary reports .bundledMissing")
      check(installer.install() == .failure(.bundledMissing), "install fails with .bundledMissing when helper absent")
    }

    // 2. Fresh install into writable systemBinDir creates symlink and reports .installed(..., inPath: true).
    do {
      let home = root.appendingPathComponent("case2-home")
      let sys = root.appendingPathComponent("case2-sys")
      let bundled = root.appendingPathComponent("case2-app/Contents/Helpers/warmth")
      try! fm.createDirectory(at: home, withIntermediateDirectories: true)
      try! fm.createDirectory(at: sys, withIntermediateDirectories: true)
      makeExecutable(bundled)

      let installer = CLIInstaller(
        bundledPath: bundled.path,
        homeDirectory: home.path,
        pathEnv: "\(sys.path):/usr/bin:/bin",
        systemBinDir: sys.path
      )
      let expectedTarget = sys.appendingPathComponent("warmth").standardized.path
      check(
        installer.status() == .notInstalled(targetPath: expectedTarget, targetDirInPath: true),
        "writable systemBinDir is chosen before install"
      )
      let installed = installer.install()
      check(
        installed == .success(.installed(path: expectedTarget, inPath: true)),
        "install into writable systemBinDir succeeds and reports inPath true"
      )
      check(
        installer.status() == .installed(path: expectedTarget, inPath: true),
        "status after system install reports .installed"
      )
      let linkDest = try? fm.destinationOfSymbolicLink(atPath: expectedTarget)
      check(linkDest == bundled.path, "symlink points to bundled helper")
    }

    // 3. Unwritable systemBinDir falls back to ~/.local/bin/warmth and detects PATH + ~/.zshrc.
    do {
      let home = root.appendingPathComponent("case3-home")
      let missingSys = root.appendingPathComponent("case3-no-sys")
      let bundled = root.appendingPathComponent("case3-app/Contents/Helpers/warmth")
      try! fm.createDirectory(at: home, withIntermediateDirectories: true)
      makeExecutable(bundled)

      let installerNoPath = CLIInstaller(
        bundledPath: bundled.path,
        homeDirectory: home.path,
        pathEnv: "/usr/bin:/bin",
        systemBinDir: missingSys.path
      )
      let localTarget = home.appendingPathComponent(".local/bin/warmth").standardized.path
      check(
        installerNoPath.status() == .notInstalled(targetPath: localTarget, targetDirInPath: false),
        "unwritable systemBinDir falls back to ~/.local/bin/warmth with inPath false"
      )
      let result = installerNoPath.install()
      check(
        result == .success(.installed(path: localTarget, inPath: false)),
        "fallback install creates ~/.local/bin and reports inPath false"
      )
      check(installerNoPath.abbreviatePath(localTarget) == "~/.local/bin/warmth", "abbreviatePath uses ~ prefix")

      let installerWithPath = CLIInstaller(
        bundledPath: bundled.path,
        homeDirectory: home.path,
        pathEnv: "\(home.path)/.local/bin:/usr/bin:/bin",
        systemBinDir: missingSys.path
      )
      check(
        installerWithPath.status() == .installed(path: localTarget, inPath: true),
        "status reports inPath true when ~/.local/bin is in PATH"
      )

      let zshrc = home.appendingPathComponent(".zshrc")
      try! "export PATH=\"$HOME/.local/bin:$PATH\"\n".write(to: zshrc, atomically: true, encoding: .utf8)
      check(
        installerNoPath.status() == .installed(path: localTarget, inPath: true),
        "status reports inPath true when ~/.zshrc configures .local/bin"
      )
    }

    // 4. Existing symlink pointing elsewhere reports .externalInstall(isSymlink: true) and install() replaces it.
    do {
      let home = root.appendingPathComponent("case4-home")
      let sys = root.appendingPathComponent("case4-sys")
      let bundled = root.appendingPathComponent("case4-app/Contents/Helpers/warmth")
      let other = root.appendingPathComponent("case4-other/warmth")
      try! fm.createDirectory(at: home, withIntermediateDirectories: true)
      try! fm.createDirectory(at: sys, withIntermediateDirectories: true)
      makeExecutable(bundled)
      makeExecutable(other)

      let target = sys.appendingPathComponent("warmth").standardized.path
      try! fm.createSymbolicLink(atPath: target, withDestinationPath: other.path)

      let installer = CLIInstaller(
        bundledPath: bundled.path,
        homeDirectory: home.path,
        pathEnv: sys.path,
        systemBinDir: sys.path
      )
      check(
        installer.status() == .externalInstall(path: target, isSymlink: true, inPath: true),
        "external symlink reports .externalInstall(isSymlink: true)"
      )
      check(
        installer.install() == .success(.installed(path: target, inPath: true)),
        "install replaces external symlink with bundled binary"
      )
    }

    // 5. Existing regular file at target is never overwritten.
    do {
      let home = root.appendingPathComponent("case5-home")
      let missingSys = root.appendingPathComponent("case5-no-sys")
      let bundled = root.appendingPathComponent("case5-app/Contents/Helpers/warmth")
      let localTarget = home.appendingPathComponent(".local/bin/warmth")
      makeExecutable(bundled)
      makeExecutable(localTarget)

      let installer = CLIInstaller(
        bundledPath: bundled.path,
        homeDirectory: home.path,
        pathEnv: "/usr/bin:/bin",
        systemBinDir: missingSys.path
      )
      check(
        installer.status() == .externalInstall(path: localTarget.standardized.path, isSymlink: false, inPath: false),
        "existing regular file reports .externalInstall(isSymlink: false)"
      )
      check(
        installer.install() == .failure(.existingFile(localTarget.standardized.path)),
        "install refuses to overwrite an existing regular file"
      )
      let stillContents = try? String(contentsOf: localTarget, encoding: .utf8)
      check(stillContents == "#!/bin/sh\necho ok\n", "existing regular file contents remain intact")
    }
  }

  do {
    // Verified self-updater tests.
    check(
      isAllowedReleaseAssetURL(URL(string: "https://github.com/freechie/warmth/releases/download/v1.0.1/Warmth.zip")!),
      "allows github.com warmth release asset URL"
    )
    check(
      isAllowedReleaseAssetURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Warmth.zip")!),
      "allows objects.githubusercontent.com redirect target"
    )
    check(
      isAllowedReleaseAssetURL(URL(string: "https://release-assets.githubusercontent.com/asset/Warmth.zip")!),
      "allows release-assets.githubusercontent.com redirect target"
    )
    check(
      !isAllowedReleaseAssetURL(URL(string: "http://github.com/freechie/warmth/releases/download/v1.0.1/Warmth.zip")!),
      "rejects insecure http asset URL"
    )
    check(
      !isAllowedReleaseAssetURL(URL(string: "https://evil.example.com/Warmth.zip")!),
      "rejects untrusted host"
    )
    check(
      !isAllowedReleaseAssetURL(URL(string: "https://github.com/other/repo/releases/download/v1.0.1/Warmth.zip")!),
      "rejects another GitHub repository path"
    )

    let validHash = String(repeating: "a1b2c3d4", count: 8)
    let checksumsText = """
      \(String(repeating: "0", count: 64))  Warmth.dmg
      \(validHash.uppercased())  Warmth.zip
      """
    check(parseSHA256Sum(from: checksumsText, forFile: "Warmth.zip") == validHash, "parses standard shasum output")
    check(parseSHA256Sum(from: "\(validHash) *dist/Warmth.zip\n", forFile: "Warmth.zip") == validHash, "parses binary-mode and path-prefixed shasum output")
    check(parseSHA256Sum(from: "abcd  Warmth.zip\n", forFile: "Warmth.zip") == nil, "rejects short hash")
    check(parseSHA256Sum(from: "\(String(repeating: "z", count: 64))  Warmth.zip\n", forFile: "Warmth.zip") == nil, "rejects non-hex hash")
    check(parseSHA256Sum(from: checksumsText, forFile: "Other.zip") == nil, "returns nil when target file absent")

    let releaseJSON = """
      {
        "tag_name": "v1.1.0",
        "assets": [
          {"name": "Warmth.zip", "browser_download_url": "https://github.com/freechie/warmth/releases/download/v1.1.0/Warmth.zip"},
          {"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/freechie/warmth/releases/download/v1.1.0/SHA256SUMS.txt"}
        ]
      }
      """.data(using: .utf8)!
    let parsed = parseReleaseInfo(from: releaseJSON)
    check(parsed?.tagName == "v1.1.0", "parseReleaseInfo extracts tag_name")
    check(parsed?.release?.version == "1.1.0", "parseReleaseInfo normalizes version")
    check(parsed?.release?.zipURL.lastPathComponent == "Warmth.zip", "parseReleaseInfo extracts Warmth.zip URL")
    check(parsed?.release?.checksumsURL.lastPathComponent == "SHA256SUMS.txt", "parseReleaseInfo extracts SHA256SUMS.txt URL")

    let badHostJSON = """
      {
        "tag_name": "v1.1.0",
        "assets": [
          {"name": "Warmth.zip", "browser_download_url": "https://evil.example.com/Warmth.zip"},
          {"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/freechie/warmth/releases/download/v1.1.0/SHA256SUMS.txt"}
        ]
      }
      """.data(using: .utf8)!
    let parsedBad = parseReleaseInfo(from: badHostJSON)
    check(parsedBad?.tagName == "v1.1.0" && parsedBad?.release == nil, "parseReleaseInfo ignores untrusted asset URL")

    let fm = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("warmth-updater-test-\(UUID().uuidString)", isDirectory: true)
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let sampleFile = root.appendingPathComponent("sample.txt")
    try! "abc".write(to: sampleFile, atomically: true, encoding: .utf8)
    let computedHash = try? sha256Hex(ofFileAt: sampleFile)
    check(
      computedHash == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      "sha256Hex computes exact SHA-256 digest"
    )

    let fakeApp = root.appendingPathComponent("Warmth.app", isDirectory: true)
    let fakeContents = fakeApp.appendingPathComponent("Contents", isDirectory: true)
    let fakeMacOS = fakeContents.appendingPathComponent("MacOS", isDirectory: true)
    try! fm.createDirectory(at: fakeMacOS, withIntermediateDirectories: true)
    check(canSelfUpdate(bundleURL: fakeApp), "writable .app bundle is eligible for self-update")
    check(!canSelfUpdate(bundleURL: sampleFile), "non-.app path is not eligible for self-update")
    check(
      !canSelfUpdate(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/123/d/Warmth.app")),
      "AppTranslocation bundle is not eligible for self-update"
    )

    func writeInfoPlist(bundleID: String, version: String) {
      let dict: [String: Any] = [
        "CFBundleIdentifier": bundleID,
        "CFBundleShortVersionString": version,
      ]
      let data = try! PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
      try! data.write(to: fakeContents.appendingPathComponent("Info.plist"))
    }

    writeInfoPlist(bundleID: WarmthConstants.bundleID, version: "1.1.0")
    var missingExecThrew = false
    do {
      try verifyStagedApp(at: fakeApp, expectedVersion: "1.1.0", runCodesign: false)
    } catch UpdateInstallError.invalidArchive {
      missingExecThrew = true
    } catch {}
    check(missingExecThrew, "verifyStagedApp rejects bundle missing warmth-swift executable")

    let fakeExec = fakeMacOS.appendingPathComponent("warmth-swift")
    try! "#!/bin/sh\n".write(to: fakeExec, atomically: true, encoding: .utf8)
    try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeExec.path)

    var validPassed = false
    do {
      try verifyStagedApp(at: fakeApp, expectedVersion: "v1.1.0", runCodesign: false)
      validPassed = true
    } catch {}
    check(validPassed, "verifyStagedApp accepts matching bundle ID, version, and executable")

    var wrongVersionThrew = false
    do {
      try verifyStagedApp(at: fakeApp, expectedVersion: "1.2.0", runCodesign: false)
    } catch UpdateInstallError.invalidArchive {
      wrongVersionThrew = true
    } catch {}
    check(wrongVersionThrew, "verifyStagedApp rejects mismatched version")

    writeInfoPlist(bundleID: "com.example.other", version: "1.1.0")
    var wrongBundleThrew = false
    do {
      try verifyStagedApp(at: fakeApp, expectedVersion: "1.1.0", runCodesign: false)
    } catch UpdateInstallError.invalidArchive {
      wrongBundleThrew = true
    } catch {}
    check(wrongBundleThrew, "verifyStagedApp rejects mismatched bundle identifier")
  }

  do {
    // Opt-in anonymous telemetry tests.
    let valid = telemetryPayload(
      appVersion: "v1.1",
      osMajor: 26,
      schedule: .sunsetToSunrise,
      licenseState: .trial,
      cliInstalled: true,
      nightShiftOK: true
    )
    check(
      valid == TelemetryPayload(
        appVersion: "1.1.0",
        osMajor: "26",
        schedule: "sunset",
        licenseState: "trial",
        cliInstalled: true,
        nightShiftOK: true
      ),
      "telemetryPayload pads 2-part version and maps schedule/license enums"
    )
    check(
      telemetryPayload(
        appVersion: "dev",
        osMajor: 15,
        schedule: .off,
        licenseState: .unlicensed,
        cliInstalled: false,
        nightShiftOK: false
      ) == nil,
      "telemetryPayload rejects non-numeric app version"
    )
    check(
      telemetryPayload(
        appVersion: "1.0.0",
        osMajor: 13,
        schedule: .custom,
        licenseState: .paid,
        cliInstalled: true,
        nightShiftOK: true
      ) == nil,
      "telemetryPayload rejects unsupported osMajor below 14"
    )

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    check(!telemetryShouldSend(optIn: false, lastSent: nil, now: now), "telemetry never sends when opted out")
    check(telemetryShouldSend(optIn: true, lastSent: nil, now: now), "telemetry sends on first opt-in ping")
    check(
      !telemetryShouldSend(optIn: true, lastSent: now.addingTimeInterval(-3600), now: now),
      "telemetry waits full 24h between sends"
    )
    check(
      telemetryShouldSend(optIn: true, lastSent: now.addingTimeInterval(-86_400), now: now),
      "telemetry sends again after 24h"
    )

    check(
      telemetryEndpointURL(serverOrigin: "https://warmth-license-production.up.railway.app")?.absoluteString
        == "https://warmth-license-production.up.railway.app/telemetry",
      "telemetryEndpointURL appends /telemetry for https origin"
    )
    check(
      telemetryEndpointURL(serverOrigin: "http://127.0.0.1:8787")?.absoluteString
        == "http://127.0.0.1:8787/telemetry",
      "telemetryEndpointURL permits local loopback for testing"
    )
    check(
      telemetryEndpointURL(serverOrigin: "http://example.com") == nil,
      "telemetryEndpointURL rejects non-https remote origins"
    )

    if let valid {
      let preview = formatTelemetryPreview(valid)
      check(preview.contains("\"app_version\" : \"1.1.0\""), "preview includes app_version")
      check(preview.contains("\"schedule\" : \"sunset\""), "preview includes schedule")
      check(!preview.contains("install_id") && !preview.contains("secret"), "preview never contains install_id or secret")
    }
  }

  do {
    // Sunset-to-Sunrise solar calculator, offset target, weekend presets, and quick ramp pause.
    let nyZone = TimeZone(identifier: "America/New_York")!
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = nyZone
    let winter = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
    let summer = cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12))!
    let winterSun = SunCalculator.sunWindow(for: winter, timeZone: nyZone)
    let summerSun = SunCalculator.sunWindow(for: summer, timeZone: nyZone)
    check((16 * 60...18 * 60).contains(winterSun.start.value), "NYC winter sunset falls between 4 PM and 6 PM")
    check((19 * 60 + 30...21 * 60).contains(summerSun.start.value), "NYC summer sunset falls between 7:30 PM and 9 PM")
    check(winterSun.start.value < summerSun.start.value, "winter sunset is earlier than summer sunset")

    let sampleSun = ScheduleWindow(start: Minute(17 * 60 + 30)!, end: Minute(7 * 60)!)
    check(sunsetOffsetFullAt(window: sampleSun, offsetMinutes: 120) == Minute(19 * 60 + 30)!, "+2h after 5:30 PM sunset is 7:30 PM")
    check(sunsetOffsetFullAt(window: sampleSun, offsetMinutes: 1000) == sampleSun.end, "huge sunset offset clamps to sunrise")

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("warmth-presets-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = MenuFiles(
      maxURL: root.appendingPathComponent("max"),
      fullURL: root.appendingPathComponent("full"),
      sectionsURL: root.appendingPathComponent("sections"),
      weekendFullURL: root.appendingPathComponent("weekend-full"),
      sunsetOffsetURL: root.appendingPathComponent("sunset-offset")
    )

    let hw = FakeHardware()
    hw.mode = .sunsetToSunrise
    hw.start = 18 * 60
    hw.end = 6 * 60
    hw.now = 19 * 60
    hw.enabled = true
    hw.current = 1
    let ramp = RampEngine(hardware: hw, files: files)
    check(ramp.setMax(80) == .retargeted || ramp.setMax(80) == .saved, "sets max on Sunset schedule")
    check(ramp.setSunsetOffset(120), "saves +2h sunset offset")
    check(files.readSunsetOffset() == 120, "persists sunset offset to disk")
    check(ramp.shownFullAt() == 20 * 60, "Sunset +2h resolves Full at to 8:00 PM")

    // Weekend Full at preset activates on weekends when no sunset offset overrides it.
    hw.mode = .custom
    hw.start = 20 * 60
    hw.end = 7 * 60
    hw.now = 21 * 60
    check(ramp.setFullAt(22 * 60) == .retargeted || ramp.setFullAt(22 * 60) == .saved, "sets weekday Full at to 10:00 PM")
    check(ramp.setWeekendFullAt(23 * 60 + 30), "sets weekend Full at to 11:30 PM")
    check(files.readWeekendFullAt() == 23 * 60 + 30, "persists weekend Full at")
    hw.isWeekend = false
    check(ramp.shownFullAt() == 22 * 60, "weekday uses weekday Full at")
    hw.isWeekend = true
    check(ramp.setWeekendFullAt(23 * 60 + 30), "re-syncs weekend Full at on weekend")
    check(ramp.shownFullAt() == 23 * 60 + 30, "weekend uses weekend Full at")

    // Quick pause stops tick writes until resume or expiry.
    hw.isWeekend = false
    hw.fakeDate = Date(timeIntervalSince1970: 1_800_000_000)
    ramp.pause(for: .oneHour)
    check(ramp.activePauseUntil() == hw.fakeDate.addingTimeInterval(3600), "1-hour pause sets pausedUntil +3600s")
    check(ramp.statusWire()?.state == "paused", "status wire reports paused while paused")
    let writesWhilePaused = hw.writes.count
    hw.now = 21 * 60 + 30
    ramp.tick()
    check(hw.writes.count == writesWhilePaused, "paused tick does not adjust warmth")

    // Advancing past pause expiry resumes ramping automatically.
    hw.fakeDate = hw.fakeDate.addingTimeInterval(3601)
    ramp.tick()
    check(ramp.activePauseUntil() == nil, "expired pause clears automatically")

    // Pause until tomorrow and explicit resume.
    ramp.pause(for: .untilTomorrow)
    check(ramp.activePauseUntil() != nil, "untilTomorrow pause activates")
    ramp.resumePause()
    check(ramp.activePauseUntil() == nil, "resumePause clears pause immediately")
  }
}

if failures > 0 {
  exit(1)
}
print("swift-tests: ok")
