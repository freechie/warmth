import CWarmth
import Foundation

// Off, Sunset to Sunrise, Custom. The menu shows them as Off, Custom, Sunset.
enum ScheduleMode: Int, Equatable {
  case off = 0
  case sunsetToSunrise = 1
  case custom = 2
}

enum MenuSection: String, Hashable {
  case schedule
  case ramp
  case appearance
}

// Turn On and Turn Off, minutes from midnight. Both have to land in one day.
struct CustomHours: Equatable {
  var from: Int
  var to: Int

  init?(from: Int, to: Int) {
    guard (0..<1440).contains(from), (0..<1440).contains(to) else { return nil }
    self.from = from
    self.to = to
  }
}

enum RampPauseKind: Equatable, Sendable {
  case oneHour
  case untilTomorrow
}

// One Night Shift status read, plus the strength read that goes with it.
// The menu, the hours line, and Full at share it.
struct NightShiftScreen: Equatable {
  var warmth: WarmthReading
  var schedule: ScheduleMode
  var customHours: CustomHours?
  var sunWindow: ScheduleWindow? = nil
  var status: NightShiftStatus?
}

func scheduleHoursText(_ mode: ScheduleMode, hours: CustomHours?, sunWindow: ScheduleWindow? = nil) -> String {
  if mode == .custom, let hours {
    return "\(clockString(Int32(hours.from)) ?? "") – \(clockString(Int32(hours.to)) ?? "")"
  }
  if mode == .sunsetToSunrise {
    if let sunWindow,
      let from = clockString(sunWindow.start.c),
      let to = clockString(sunWindow.end.c),
      !from.isEmpty, !to.isEmpty
    {
      return "\(from) – \(to)"
    }
    return "Sunset – Sunrise"
  }
  return "—"
}

struct MenuSnapshot: Equatable {
  var warmth: WarmthReading
  var schedule: ScheduleMode
  var customHours: CustomHours?
  var sunWindow: ScheduleWindow? = nil
  var darkModeOn: Bool
  var trueTone: Bool?
  var rampLicensed: Bool
  var maxPercent: Int
  var fullAtMinute: Int?
  var weekendFullAtMinute: Int? = nil
  var sunsetOffsetMinutes: Int? = nil
  var pausedUntil: Date? = nil
  var collapsed: Set<MenuSection>
  var showWarmthInBar: Bool

  static let unavailable = MenuSnapshot(
    warmth: .unavailable,
    schedule: .off,
    customHours: nil,
    sunWindow: nil,
    darkModeOn: false,
    trueTone: nil,
    rampLicensed: false,
    maxPercent: 0,
    fullAtMinute: nil,
    weekendFullAtMinute: nil,
    sunsetOffsetMinutes: nil,
    pausedUntil: nil,
    collapsed: [.appearance],
    showWarmthInBar: true
  )
}

func menuHeaderTitle(rampLicensed: Bool) -> String {
  rampLicensed ? "Warmth Pro" : "Warmth"
}

enum MenuIntent: Equatable {
  case setWarmth(Warmth)
  case setWarmthAndMax(Warmth, max: Int)
  case stageWarmth(Warmth)
  case setSchedule(ScheduleMode)
  case setCustomHours(from: Int, to: Int)
  case setMax(Int)
  case setFullAt(Int)
  case setWeekendFullAt(Int?)
  case setSunsetOffset(Int?)
  case pauseRamp(RampPauseKind)
  case resumeRamp
  case toggle(MenuSection)
  case setDarkMode(Bool)
  case setTrueTone(Bool)
}

// Slider magnet with hysteresis (System Settings feel): catch the thumb within
// `enter` of mid, then hold it at mid until the pointer is `exit` or more away,
// so a held thumb covers 48...52 catch / 47...53 hold (softer than ±3/±6).
// One threshold flips at the same point both ways and the thumb chatters there;
// two thresholds do not.
func shouldStaySnapped(raw: Int, snapped: Bool, mid: Int = WarmthConstants.sliderMidpoint, enter: Int = 2, exit: Int = 4) -> Bool {
  let distance = abs(raw - mid)
  return snapped ? distance < exit : distance <= enter
}

// The status item next to the icon. N% or Off, and nothing when the reading
// cannot be one of those. showWarmthInBar defaults on; off leaves the title empty.
// The shared menubar file. A missing warmth line stays shown, which is this
// app's default. An explicit "warmth off" hides the percent.
private final class MenuBarPrefsCache: @unchecked Sendable {
  static let shared = MenuBarPrefsCache()
  private let lock = NSLock()
  private var valid = false
  private var ino: ino_t = 0
  private var size: off_t = 0
  private var mtimeSec: Int = 0
  private var mtimeNsec: Int = 0
  private var cachedText = ""

  func read(path: String) -> String {
    lock.lock()
    defer { lock.unlock() }
    var st = stat()
    if stat(path, &st) != 0 {
      valid = false
      cachedText = ""
      return ""
    }
    if valid, ino == st.st_ino, size == st.st_size,
      mtimeSec == st.st_mtimespec.tv_sec, mtimeNsec == st.st_mtimespec.tv_nsec
    {
      return cachedText
    }
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
      valid = false
      cachedText = ""
      return ""
    }
    valid = true
    ino = st.st_ino
    size = st.st_size
    mtimeSec = st.st_mtimespec.tv_sec
    mtimeNsec = st.st_mtimespec.tv_nsec
    cachedText = text
    return text
  }

  func invalidate() {
    lock.lock()
    valid = false
    cachedText = ""
    lock.unlock()
  }
}

private func menuBarPrefsFile() -> String {
  NSHomeDirectory() + "/Library/Application Support/warmth/menubar"
}

func menuBarWarmthShown() -> Bool {
  menuBarWarmthShown(in: MenuBarPrefsCache.shared.read(path: menuBarPrefsFile()))
}

func menuBarSetWarmthShown(_ shown: Bool) -> Bool {
  menuBarSet("warmth", shown ? "on" : "off")
}

func barTint() -> BarTint {
  barTint(in: MenuBarPrefsCache.shared.read(path: menuBarPrefsFile()))
}

func menuBarSetTint(_ tint: BarTint) -> Bool {
  menuBarSet("tint", barTintText(tint))
}

func writeFileAtomic0600(_ data: Data, to url: URL) -> Bool {
  let fm = FileManager.default
  let dir = url.deletingLastPathComponent()
  do {
    try fm.createDirectory(
      at: dir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
  } catch {
    return false
  }
  let tmp = url.path + ".\(getpid()).\(UUID().uuidString).new"
  let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR)
  guard fd >= 0 else { return false }
  let wrote = data.withUnsafeBytes { raw -> Bool in
    guard let base = raw.baseAddress else { return raw.isEmpty }
    var done = 0
    while done < raw.count {
      let n = write(fd, base.advanced(by: done), raw.count - done)
      if n < 0 {
        if errno == EINTR { continue }
        return false
      }
      if n == 0 { return false }
      done += n
    }
    return true
  } && {
    while fsync(fd) != 0 {
      if errno != EINTR { return false }
    }
    return true
  }()
  close(fd)
  guard wrote, rename(tmp, url.path) == 0 else {
    unlink(tmp)
    return false
  }
  let dfd = open(dir.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
  if dfd >= 0 {
    while fsync(dfd) != 0 && errno == EINTR {}
    close(dfd)
  }
  return true
}

private func menuBarSet(_ key: String, _ value: String) -> Bool {
  let path = menuBarPrefsFile()
  let url = URL(fileURLWithPath: path)
  let existing: String
  if FileManager.default.fileExists(atPath: path) {
    guard let raw = try? Data(contentsOf: url) else {
      return false
    }
    existing = String(data: raw, encoding: .utf8) ?? ""
  } else {
    existing = ""
  }
  let text = menuBarText(setting: key, value: value, in: existing)
  guard writeFileAtomic0600(Data(text.utf8), to: url) else {
    return false
  }
  MenuBarPrefsCache.shared.invalidate()
  return true
}

func menuBarWarmthShown(in text: String) -> Bool {
  guard let value = menuBarPrefs(in: text)["warmth"] else { return true }
  return value == "on"
}

// Accent follows System Settings. A primary is one of the system colors.
// Custom is the color from the macOS color picker, stored as rrggbb.
enum BarPrimary: String, Equatable, CaseIterable {
  case blue, purple, pink, red, orange, yellow, green, graphite
}

enum BarTint: Equatable {
  case accent
  case primary(BarPrimary)
  case custom(red: Int, green: Int, blue: Int)
}

func barTint(in text: String) -> BarTint {
  guard let value = menuBarPrefs(in: text)["tint"] else { return .accent }
  return barTint(parsing: value)
}

func rgb(hex: String) -> (Int, Int, Int)? {
  guard hex.count == 6, let value = Int(hex, radix: 16), value >= 0, value <= 0xFFFFFF else { return nil }
  return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
}

func barTint(parsing value: String) -> BarTint {
  let text = value.trimmingCharacters(in: .whitespaces).lowercased()
  if text == "accent" { return .accent }
  if let primary = BarPrimary(rawValue: text) { return .primary(primary) }
  let parts = text.split(separator: " ").map(String.init)
  if parts.count == 2, parts[0] == "custom", let color = rgb(hex: parts[1]) {
    return .custom(red: color.0, green: color.1, blue: color.2)
  }
  return .accent
}

func barTintText(_ tint: BarTint) -> String {
  switch tint {
  case .accent:
    "accent"
  case .primary(let primary):
    primary.rawValue
  case .custom(let red, let green, let blue):
    String(format: "custom %02x%02x%02x", red, green, blue)
  }
}

func menuBarPrefs(in text: String) -> [String: String] {
  var prefs: [String: String] = [:]
  for line in text.split(separator: "\n") {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { continue }
    let value = parts[1].trimmingCharacters(in: .whitespaces)
    guard !parts[0].isEmpty, !value.isEmpty else { continue }
    prefs[parts[0]] = value
  }
  return prefs
}

func menuBarText(setting key: String, value: String, in existing: String) -> String {
  var prefs = menuBarPrefs(in: existing)
  prefs[key] = value
  return prefs.keys.sorted().map { "\($0) \(prefs[$0]!)\n" }.joined()
}

func statusItemTitle(for reading: WarmthReading, showWarmthInBar: Bool) -> String {
  guard showWarmthInBar else { return "" }
  switch reading {
  case .on(let warmth): return "\(warmth.percent)%"
  case .off: return "Off"
  case .unreadable, .unavailable: return ""
  }
}

// The bar text shows when it changes, then hides. A later refresh of the same
// text stays hidden, so the ramp tick does not bring the percent back.
struct MenuBarTitleReveal: Equatable {
  var text: String
  var visible: Bool
}

func menuBarTitleReveal(current: String, previous: String, visible: Bool) -> MenuBarTitleReveal {
  if current.isEmpty {
    return MenuBarTitleReveal(text: "", visible: false)
  }
  if current != previous {
    return MenuBarTitleReveal(text: current, visible: true)
  }
  return MenuBarTitleReveal(text: previous, visible: visible)
}

struct RampControls: Equatable {
  var maxEnabled: Bool
  var fullAtEnabled: Bool
  var showsPro: Bool
}

func rampControls(licensed: Bool, schedule: ScheduleMode) -> RampControls {
  RampControls(
    maxEnabled: licensed,
    fullAtEnabled: licensed && (schedule == .custom || schedule == .sunsetToSunrise),
    showsPro: !licensed
  )
}

// The License status line. Waiting for checkout is the only line a refresh
// keeps, and only while this Mac is unlicensed. A notice is painted after
// that refresh and does not come back from `held`.
enum LicenseTone: Equatable {
  case secondary
  case orange
  case green
}

enum LicenseLine: Equatable {
  case notActive
  case waitingForCheckout
  case trial(Int)
  case trialEnded
  case active
  case activeThrough(String)
  case ends(String)
  case notice(String, LicenseTone)
}

// Other Macs is only the licensed Mac adding a seat. A free Mac sees nothing;
// the second Mac redeems the code via `warmth license <code>`.
struct OtherMacsShown: Equatable {
  var addAnother: Bool
}

func otherMacsShown(licensed: Bool) -> OtherMacsShown {
  OtherMacsShown(addAnother: licensed)
}

func licenseLineToShow(
  licensed: Bool,
  until: String?,
  renewingSoon: Bool,
  trialDaysLeft: Int = 0,
  trialEnded: Bool = false,
  held: LicenseLine?
) -> LicenseLine {
  if !licensed, held == .waitingForCheckout {
    return .waitingForCheckout
  }
  if licensed, let until {
    return renewingSoon ? .ends(until) : .activeThrough(until)
  }
  if licensed {
    return .active
  }
  if trialDaysLeft > 0 {
    return .trial(trialDaysLeft)
  }
  if trialEnded {
    return .trialEnded
  }
  return .notActive
}

func licenseLineText(_ line: LicenseLine) -> String {
  switch line {
  case .notActive:
    "Not active"
  case .waitingForCheckout:
    "Waiting for checkout…"
  case .trial(let days):
    days == 1 ? "Free trial · 1 day left" : (days <= 3 ? "Trial ends in \(days) days" : "Free trial · \(days) days left")
  case .trialEnded:
    "Trial ended"
  case .active:
    "Active"
  case .activeThrough(let day):
    "Active through \(day)"
  case .ends(let day):
    "Ends \(day)"
  case .notice(let text, _):
    text
  }
}

func licenseLineTone(_ line: LicenseLine) -> LicenseTone {
  switch line {
  case .notActive, .trialEnded:
    .secondary
  case .waitingForCheckout:
    .orange
  case .trial(let days):
    days <= 3 ? .orange : .green
  case .active, .activeThrough:
    .green
  case .ends:
    .orange
  case .notice(_, let tone):
    tone
  }
}

// A saved max is 1...100. Anything else is unset: the slider shows a
// stand-in and the label is an em dash.
struct MaxSliderDisplay: Equatable {
  var value: Int
  var text: String
}

// Warmth above the current max lifts it. Warmth below leaves it. A drag folds
// samples in order, so a later lower value does not pull the max down.
func maxFollowingWarmth(max current: Int, warmth: Int) -> Int {
  warmth > current ? warmth : current
}

func maxSliderDisplay(saved: Int, warmth: WarmthReading) -> MaxSliderDisplay {
  if (1...100).contains(saved) {
    return MaxSliderDisplay(value: saved, text: "\(saved)%")
  }
  let fallback: Int
  if case .on(let warmth) = warmth, (1...100).contains(warmth.percent) {
    fallback = warmth.percent
  } else {
    fallback = 50
  }
  return MaxSliderDisplay(value: fallback, text: "—")
}

func menuCalendar() -> Calendar {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .autoupdatingCurrent
  return calendar
}

func date(minute: Int, on day: Date = Date(), calendar: Calendar = menuCalendar()) -> Date? {
  guard (0..<1440).contains(minute) else { return nil }
  var parts = calendar.dateComponents([.year, .month, .day], from: day)
  parts.hour = minute / 60
  parts.minute = minute % 60
  parts.second = 0
  return calendar.date(from: parts)
}

func minute(of date: Date, calendar: Calendar = menuCalendar()) -> Int {
  let parts = calendar.dateComponents([.hour, .minute], from: date)
  let value = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
  return (0..<1440).contains(value) ? value : 0
}

/// Fixed DST-free GMT calendar and reference day (2026-01-01T00:00:00Z) for
/// abstract time-of-day NSDatePickers so 02:00-02:59 never shifts +1 hour on
/// spring-forward DST days.
let pickerReferenceDay = Date(timeIntervalSince1970: 1_767_225_600)

func pickerCalendar() -> Calendar {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  return calendar
}

func pickerDate(minute: Int) -> Date? {
  date(minute: minute, on: pickerReferenceDay, calendar: pickerCalendar())
}

func pickerMinute(of date: Date) -> Int {
  minute(of: date, calendar: pickerCalendar())
}

func collapsedSections(in text: String) -> Set<MenuSection> {
  var sections = Set<MenuSection>()
  for line in text.components(separatedBy: "\n") {
    let name = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if let section = MenuSection(rawValue: name) {
      sections.insert(section)
    }
  }
  return sections
}

func collapsedSectionsText(_ sections: Set<MenuSection>) -> String {
  let names = sections.map(\.rawValue).sorted()
  guard !names.isEmpty else { return "" }
  return names.joined(separator: "\n") + "\n"
}

func savedNumber(in data: Data, lo: Int, hi: Int) -> Int? {
  guard data.count <= 63, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
    return nil
  }
  let scalars = Array(text.unicodeScalars)
  let isSpace: (Unicode.Scalar) -> Bool = { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" }
  var index = 0
  while index < scalars.count, isSpace(scalars[index]) {
    index += 1
  }
  let start = index
  while index < scalars.count, (0x30...0x39).contains(scalars[index].value) {
    index += 1
  }
  guard index > start else { return nil }
  guard scalars[index...].allSatisfy(isSpace) else {
    return nil
  }
  guard let value = Int(String(String.UnicodeScalarView(scalars[start..<index]))), (lo...hi).contains(value) else {
    return nil
  }
  return value
}

// Max, full, and section collapse live under the Swift app's support folder.
// Writes stay there. A missing max or full is read from the old warmth
// files so a value saved before the move still shows.
struct MenuFiles {
  var maxURL: URL
  var fullURL: URL
  var sectionsURL: URL
  var weekendFullURL: URL? = nil
  var sunsetOffsetURL: URL? = nil
  var legacyMaxURL: URL? = nil
  var legacyFullURL: URL? = nil

  static let swiftBundleID = WarmthConstants.bundleID

  static func live() -> MenuFiles {
    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)
    let swift = base.appendingPathComponent(swiftBundleID, isDirectory: true)
    let previous = base.appendingPathComponent("warmth", isDirectory: true)
    return MenuFiles(
      maxURL: swift.appendingPathComponent("max"),
      fullURL: swift.appendingPathComponent("full"),
      sectionsURL: swift.appendingPathComponent("sections"),
      weekendFullURL: swift.appendingPathComponent("weekend-full"),
      sunsetOffsetURL: swift.appendingPathComponent("sunset-offset"),
      legacyMaxURL: previous.appendingPathComponent("max"),
      legacyFullURL: previous.appendingPathComponent("full")
    )
  }

  func readMax() -> Int? {
    if FileManager.default.fileExists(atPath: maxURL.path) {
      return readNumber(at: maxURL, lo: 1, hi: 100)
    }
    guard let legacyMaxURL else { return nil }
    return readNumber(at: legacyMaxURL, lo: 1, hi: 100)
  }

  func writeMax(_ value: Int) -> Bool {
    guard (1...100).contains(value) else { return false }
    return write(text: "\(value)\n", to: maxURL)
  }

  func readFullAt() -> Int? {
    if FileManager.default.fileExists(atPath: fullURL.path) {
      return readNumber(at: fullURL, lo: 0, hi: 1439)
    }
    guard let legacyFullURL else { return nil }
    return readNumber(at: legacyFullURL, lo: 0, hi: 1439)
  }

  func writeFullAt(_ minute: Int) -> Bool {
    guard (0..<1440).contains(minute) else { return false }
    return write(text: "\(minute)\n", to: fullURL)
  }

  func readWeekendFullAt() -> Int? {
    guard let url = weekendFullURL else { return nil }
    return readNumber(at: url, lo: 0, hi: 1439)
  }

  func writeWeekendFullAt(_ minute: Int?) -> Bool {
    guard let url = weekendFullURL else { return true }
    guard let minute else {
      try? FileManager.default.removeItem(at: url)
      return true
    }
    guard (0..<1440).contains(minute) else { return false }
    return write(text: "\(minute)\n", to: url)
  }

  func readSunsetOffset() -> Int? {
    guard let url = sunsetOffsetURL else { return nil }
    return readNumber(at: url, lo: 15, hi: 480)
  }

  func writeSunsetOffset(_ minutes: Int?) -> Bool {
    guard let url = sunsetOffsetURL else { return true }
    guard let minutes else {
      try? FileManager.default.removeItem(at: url)
      return true
    }
    guard (15...480).contains(minutes) else { return false }
    return write(text: "\(minutes)\n", to: url)
  }

  func readCollapsed() -> Set<MenuSection> {
    guard let text = try? String(contentsOf: sectionsURL, encoding: .utf8) else {
      return FileManager.default.fileExists(atPath: sectionsURL.path) ? [] : [.appearance]
    }
    return collapsedSections(in: text)
  }

  func writeCollapsed(_ sections: Set<MenuSection>) -> Bool {
    write(text: collapsedSectionsText(sections), to: sectionsURL)
  }

  private func readNumber(at url: URL, lo: Int, hi: Int) -> Int? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return savedNumber(in: data, lo: lo, hi: hi)
  }

  private func write(text: String, to url: URL) -> Bool {
    writeFileAtomic0600(Data(text.utf8), to: url)
  }
}

// Applies one intent and returns the snapshot the menu should show.
// Warmth, Max, and Full at go through RampEngine, the only writer of the
// max and full files. A live drag stages through WarmthSource. Schedule,
// Dark mode, and True Tone go through the closures. Sections use MenuFiles.
@MainActor
final class MenuFacade {
  private let warmth: any WarmthSource
  private let ramp: RampEngine

  func handleClockOrWakeChange() {
    ramp.handleClockOrWakeChange()
  }
  private let files: MenuFiles
  var showWarmthInBar: Bool
  private let schedule: @MainActor () -> ScheduleMode
  private let changeSchedule: @MainActor (ScheduleMode) -> Bool
  private let darkMode: @MainActor () -> Bool
  private let changeDarkMode: @MainActor (Bool) -> Void
  private let trueTone: @MainActor () -> Bool?
  private let changeTrueTone: @MainActor (Bool) -> Bool
  private let customWindow: @MainActor () -> CustomHours?
  private let changeCustomWindow: @MainActor (Int, Int) -> Bool
  // One status read for the whole snapshot. Tests omit it and use the closures.
  private let screen: (@MainActor () -> NightShiftScreen)?
  private var collapsed: Set<MenuSection>

  init(
    warmth: any WarmthSource,
    ramp: RampEngine,
    files: MenuFiles,
    schedule: @escaping @MainActor () -> ScheduleMode,
    changeSchedule: @escaping @MainActor (ScheduleMode) -> Bool,
    darkMode: @escaping @MainActor () -> Bool,
    changeDarkMode: @escaping @MainActor (Bool) -> Void,
    trueTone: @escaping @MainActor () -> Bool?,
    changeTrueTone: @escaping @MainActor (Bool) -> Bool,
    customWindow: @escaping @MainActor () -> CustomHours? = { nil },
    changeCustomWindow: @escaping @MainActor (Int, Int) -> Bool = { _, _ in false },
    showWarmthInBar: Bool = true,
    screen: (@MainActor () -> NightShiftScreen)? = nil
  ) {
    self.warmth = warmth
    self.ramp = ramp
    self.files = files
    self.schedule = schedule
    self.changeSchedule = changeSchedule
    self.darkMode = darkMode
    self.changeDarkMode = changeDarkMode
    self.trueTone = trueTone
    self.changeTrueTone = changeTrueTone
    self.customWindow = customWindow
    self.changeCustomWindow = changeCustomWindow
    self.showWarmthInBar = showWarmthInBar
    self.screen = screen
    self.collapsed = files.readCollapsed()
  }

  func currentWarmth() -> WarmthReading {
    warmth.read()
  }

  func snapshot() -> MenuSnapshot {
    let seen = screen?()
    let fullAt: Int?
    if let seen {
      fullAt = ramp.shownFullAt(status: seen.status, now: ramp.minuteNow())
    } else {
      fullAt = ramp.shownFullAt()
    }
    return MenuSnapshot(
      warmth: seen?.warmth ?? warmth.read(),
      schedule: seen?.schedule ?? schedule(),
      customHours: seen?.customHours ?? customWindow(),
      sunWindow: seen?.sunWindow,
      darkModeOn: darkMode(),
      trueTone: trueTone(),
      rampLicensed: ramp.isLicensed,
      maxPercent: ramp.settings.max?.percent ?? 0,
      fullAtMinute: fullAt,
      weekendFullAtMinute: ramp.settings.weekendFullAtClock?.value,
      sunsetOffsetMinutes: ramp.settings.sunsetOffsetMinutes,
      pausedUntil: ramp.activePauseUntil(),
      collapsed: collapsed,
      showWarmthInBar: showWarmthInBar
    )
  }

  // The 60s timer while the menu is open: one ramp step, then the menu.
  func snapshotAfterTick() -> MenuSnapshot {
    ramp.tick()
    return snapshot()
  }

  // The 60s timer while the menu is closed. The bar needs the warmth after
  // the step. menuWillOpen reads the rest.
  func warmthAfterTick() -> WarmthReading {
    ramp.tick()
    return ramp.lastTickReading ?? warmth.read()
  }

  // Live drag: no snapshot, so each tick costs only the strength write.
  func stageWarmth(_ warmth: Warmth) {
    self.warmth.stage(warmth)
  }

  // One warmthd.sock line → one token reply. English stays in the CLI.
  private func stripPrefix(_ prefix: String, from line: String) -> String? {
    guard line.hasPrefix(prefix) else { return nil }
    return String(line.dropFirst(prefix.count))
  }

  func reply(
    to line: String,
    loginOn: @MainActor () -> Bool,
    setLogin: @MainActor (Bool) -> String
  ) -> String {
    let command = line.withCString { nsDaemonCommand($0) }
    switch command {
    case kNSCommandUnknown:
      return "failed"
    case kNSCommandStatus:
      guard let wire = ramp.statusWire() else { return "failed" }
      return statusWireLine(now: wire.now, max: wire.max, state: wire.state, full: wire.full)
    case kNSCommandMax:
      guard let arg = stripPrefix("max ", from: line),
        let value = parseCommandNumber(arg, lo: 1, hi: 100)
      else { return "failed" }
      switch ramp.setMaxFromCommand(value) {
      case .locked: return "locked"
      case .invalid, .saveFailed: return "failed"
      case .saved, .retargeted, .capped:
        return "\(ramp.settings.max?.percent ?? value)"
      }
    case kNSCommandRamp:
      guard let arg = stripPrefix("ramp ", from: line),
        let minute = parseCommandNumber(arg, lo: 0, hi: 1439)
      else { return "failed" }
      switch ramp.setFullAtFromCommand(minute) {
      case .locked: return "locked"
      case .invalid, .needsCustomSchedule, .saveFailed, .refusedOutsideSchedule:
        return "failed"
      case .early, .saved, .retargeted, .heldAtMax:
        return "\(minute)"
      }
    case kNSCommandWarmth:
      guard let value = parseCommandNumber(line, lo: 0, hi: 100), let warmth = Warmth(value)
      else { return "failed" }
      guard ramp.applyWarmth(warmth) else { return "failed" }
      switch self.warmth.read() {
      case .on(let held): return "\(held.percent)"
      case .off: return "0"
      case .unreadable, .unavailable: return "failed"
      }
    case kNSCommandSchedule:
      if line == "schedule" {
        return scheduleWireName(schedule())
      }
      guard let arg = stripPrefix("schedule ", from: line),
        let mode = scheduleMode(wire: arg),
        changeSchedule(mode)
      else { return "failed" }
      return scheduleWireName(schedule())
    case kNSCommandClock:
      if line == "clock" {
        return hourCycleIs24() ? "24" : "12"
      }
      guard let cycleText = stripPrefix("clock ", from: line) else { return "failed" }
      let cycle: Int32
      if cycleText == "24" { cycle = 24 }
      else if cycleText == "12" { cycle = 12 }
      else { return "failed" }
      guard writeHourCycle(cycle) else { return "failed" }
      return "\(cycle)"
    case kNSCommandLogin:
      if line == "login" {
        return onOffReply(loginOn())
      }
      guard let arg = stripPrefix("login ", from: line), let on = onOffWire(arg) else {
        return "failed"
      }
      if on, loginOn() { return onOffReply(true) }
      return setLogin(on)
    case kNSCommandDark:
      if line == "dark" {
        return onOffReply(darkMode())
      }
      guard let arg = stripPrefix("dark ", from: line), let on = onOffWire(arg) else {
        return "failed"
      }
      changeDarkMode(on)
      guard darkMode() == on else { return "failed" }
      return onOffReply(on)
    case kNSCommandTone:
      if line == "tone" {
        guard let on = trueTone() else { return "unsupported" }
        return onOffReply(on)
      }
      guard let arg = stripPrefix("tone ", from: line), let on = onOffWire(arg) else {
        return "failed"
      }
      guard trueTone() != nil else { return "unsupported" }
      guard changeTrueTone(on), trueTone() == on else { return "failed" }
      return onOffReply(on)
    default:
      return "failed"
    }
  }

  func apply(_ intent: MenuIntent) -> MenuSnapshot {
    switch intent {
    case .setWarmth(let warmth):
      ramp.applyWarmth(warmth)
    case .setWarmthAndMax(let warmth, let max):
      ramp.applyWarmth(warmth, max: max)
    case .stageWarmth(let warmth):
      stageWarmth(warmth)
    case .setSchedule(let mode):
      _ = changeSchedule(mode)
    case .setCustomHours(let from, let to):
      guard CustomHours(from: from, to: to) != nil else { break }
      _ = changeCustomWindow(from, to)
    case .setMax(let percent):
      ramp.setMax(percent)
    case .setFullAt(let minute):
      ramp.setFullAt(minute)
    case .setWeekendFullAt(let minute):
      _ = ramp.setWeekendFullAt(minute)
    case .setSunsetOffset(let minutes):
      _ = ramp.setSunsetOffset(minutes)
    case .pauseRamp(let kind):
      ramp.pause(for: kind)
    case .resumeRamp:
      ramp.resumePause()
    case .toggle(let section):
      toggle(section)
    case .setDarkMode(let on):
      changeDarkMode(on)
    case .setTrueTone(let on):
      if trueTone() != nil {
        _ = changeTrueTone(on)
      }
    }
    return snapshot()
  }

  private func toggle(_ section: MenuSection) {
    if collapsed.contains(section) {
      collapsed.remove(section)
    } else {
      collapsed.insert(section)
    }
    _ = files.writeCollapsed(collapsed)
  }
}

// The update status line. Checking is only the fetch in flight. A failed
// automatic check restores the standing line. Check Now says the fetch failed.
enum UpdateLine: Equatable {
  case notCheckedYet
  case checking
  case notice(String)
}

func updateLineText(_ line: UpdateLine) -> String {
  switch line {
  case .notCheckedYet:
    "Not checked yet."
  case .checking:
    "Checking…"
  case .notice(let text):
    text
  }
}

func updateLineWhileFetching(manual: Bool, standing: UpdateLine) -> UpdateLine {
  if manual || standing == .notCheckedYet {
    return .checking
  }
  return standing
}

func updateLineAfterFetch(manual: Bool, standing: UpdateLine, notice: String?) -> UpdateLine {
  if let notice {
    return .notice(notice)
  }
  if manual {
    return .notice(WarmthConstants.updateCheckFailedNotice)
  }
  switch standing {
  case .checking:
    return .notCheckedYet
  case .notCheckedYet, .notice:
    return standing
  }
}

func updateNotice(local: String, remoteTag: String) -> String {
  let remote = updateVersion(remoteTag)
  if remote.isEmpty { return WarmthConstants.updateCheckFailedNotice }
  if updateVersionIsNewer(remote, than: updateVersion(local)) {
    return "Version \(remote) is available."
  }
  return WarmthConstants.upToDateNotice
}

func isUpdateAvailableNotice(_ text: String) -> Bool {
  text.hasPrefix("Version ") && text.hasSuffix(" is available.")
}

// A saved update line is shown only when this app would have written it.
// A release tag is one to three numeric parts, so the GitHub name cannot
// become the sentence in Settings.
func trustedUpdateNotice(_ text: String) -> String? {
  if text == WarmthConstants.upToDateNotice || text == WarmthConstants.updateCheckFailedNotice
    || text == WarmthConstants.noReleasePublishedNotice
  {
    return text
  }
  let prefix = "Version "
  let suffix = " is available."
  guard text.count > prefix.count + suffix.count,
    text.hasPrefix(prefix), text.hasSuffix(suffix)
  else { return nil }
  let version = String(text.dropFirst(prefix.count).dropLast(suffix.count))
  guard !version.isEmpty, updateVersion(version) == version else { return nil }
  return text
}

/// Validates a cached update notice against the running app version so an
/// old "Version X is available." notice does not linger after upgrading to X.
func resolvedSavedUpdateNotice(_ saved: String, localVersion: String) -> String? {
  guard let trusted = trustedUpdateNotice(saved) else { return nil }
  guard isUpdateAvailableNotice(trusted) else { return trusted }
  let prefix = "Version "
  let suffix = " is available."
  let remote = String(trusted.dropFirst(prefix.count).dropLast(suffix.count))
  let local = updateVersion(localVersion)
  if !local.isEmpty, !updateVersionIsNewer(remote, than: local) {
    return WarmthConstants.upToDateNotice
  }
  return trusted
}

// A release is 1 to 3 numbers, then an optional pre-release such as
// alpha.1. The pre-release is letters and digits only, so a tag cannot
// carry a second command into the Settings line.
private struct ReleaseVersion {
  var numbers: [Int]
  var labels: [String]
  var text: String
}

private func releaseVersion(_ text: String) -> ReleaseVersion? {
  var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !value.isEmpty else { return nil }
  if value.first == "v" || value.first == "V" {
    value.removeFirst()
  }
  let pieces = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
  guard let core = pieces.first, (1...3).contains(core.split(separator: ".", omittingEmptySubsequences: false).count)
  else { return nil }
  var numbers: [Int] = []
  for part in core.split(separator: ".", omittingEmptySubsequences: false) {
    guard (1...4).contains(part.count), part.allSatisfy({ $0 >= "0" && $0 <= "9" }), let number = Int(part)
    else { return nil }
    numbers.append(number)
  }
  var labels: [String] = []
  if pieces.count == 2 {
    let parts = pieces[1].split(separator: ".", omittingEmptySubsequences: false)
    guard (1...4).contains(parts.count) else { return nil }
    for part in parts {
      let safe = part.allSatisfy {
        ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z")
      }
      guard (1...20).contains(part.count), safe else { return nil }
      labels.append(String(part))
    }
  }
  let numbersText = numbers.map(String.init).joined(separator: ".")
  let shown = labels.isEmpty ? numbersText : numbersText + "-" + labels.joined(separator: ".")
  return ReleaseVersion(numbers: numbers, labels: labels, text: shown)
}

private func updateVersion(_ text: String) -> String {
  releaseVersion(text)?.text ?? ""
}

private func updateVersionIsNewer(_ remote: String, than local: String) -> Bool {
  guard let newer = releaseVersion(remote), let here = releaseVersion(local) else { return false }
  let count = max(newer.numbers.count, here.numbers.count)
  for index in 0..<count {
    let left = index < newer.numbers.count ? newer.numbers[index] : 0
    let right = index < here.numbers.count ? here.numbers[index] : 0
    if left != right { return left > right }
  }
  if newer.labels.isEmpty { return !here.labels.isEmpty }
  if here.labels.isEmpty { return false }
  let labels = max(newer.labels.count, here.labels.count)
  for index in 0..<labels {
    if index >= newer.labels.count { return false }
    if index >= here.labels.count { return true }
    let left = newer.labels[index]
    let right = here.labels[index]
    let leftNumber = Int(left)
    let rightNumber = Int(right)
    if let leftNumber, let rightNumber {
      if leftNumber != rightNumber { return leftNumber > rightNumber }
    } else if leftNumber != nil || rightNumber != nil {
      // SemVer 2.0.0 §11.4.1: numeric identifiers always have lower precedence than non-numeric.
      return rightNumber != nil
    } else {
      let cmp = left.caseInsensitiveCompare(right)
      if cmp != .orderedSame { return cmp == .orderedDescending }
    }
  }
  return false
}

struct DiagnosticsInput {
  let appVersion: String
  let osVersion: String
  let arch: String
  let installID: String?
  let licenseStatus: String
  let serverOrigin: String?
  let snapshot: MenuSnapshot
  let frameworks: String
}

func formatDiagnosticsReport(_ input: DiagnosticsInput) -> String {
  let warmthText: String
  switch input.snapshot.warmth {
  case .on(let warmth):
    warmthText = "\(warmth.percent)%"
  case .off:
    warmthText = "Off"
  case .unreadable:
    warmthText = "unreadable"
  case .unavailable:
    warmthText = "unavailable"
  }

  let scheduleText: String
  switch input.snapshot.schedule {
  case .off:
    scheduleText = "Off"
  case .sunsetToSunrise:
    scheduleText = "Sunset to Sunrise"
  case .custom:
    if let hours = input.snapshot.customHours {
      let from = clockString(Int32(hours.from)) ?? ""
      let to = clockString(Int32(hours.to)) ?? ""
      scheduleText = (!from.isEmpty && !to.isEmpty) ? "Custom (\(from) – \(to))" : "Custom"
    } else {
      scheduleText = "Custom"
    }
  }

  let maxText = input.snapshot.maxPercent >= 1 ? "\(input.snapshot.maxPercent)%" : "—"
  let fullAtText: String
  if let minute = input.snapshot.fullAtMinute,
     let formatted = clockString(Int32(minute)), !formatted.isEmpty
  {
    fullAtText = formatted
  } else {
    fullAtText = "—"
  }

  let trueToneText: String
  if let on = input.snapshot.trueTone {
    trueToneText = on ? "on" : "off"
  } else {
    trueToneText = "unavailable"
  }

  let installText = (input.installID?.isEmpty == false) ? input.installID! : "not set"
  let serverText = (input.serverOrigin?.isEmpty == false) ? input.serverOrigin! : "not configured"
  var lines = [
    "Warmth: \(input.appVersion)",
    "macOS: \(input.osVersion) (\(input.arch))",
    "Install ID: \(installText)",
    "License: \(input.licenseStatus)",
    "Server: \(serverText)",
    "Display warmth: \(warmthText)",
    "Schedule: \(scheduleText)",
    "Ramp Max: \(maxText)",
    "Full at: \(fullAtText)",
    "Dark mode: \(input.snapshot.darkModeOn ? "on" : "off")",
    "True Tone: \(trueToneText)",
  ]
  let fw = input.frameworks.trimmingCharacters(in: .whitespacesAndNewlines)
  if !fw.isEmpty {
    lines.append(fw)
  }
  return lines.joined(separator: "\n") + "\n"
}
