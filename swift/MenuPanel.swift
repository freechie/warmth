import AppKit
import CWarmth

final class ReleaseSlider: NSSlider {
  var commitsOnRelease = false
  var onVisualStateChanged: (@MainActor () -> Void)?
  var onTrackingChanged: (@MainActor (Bool) -> Void)?
  private var releasing = false
  private var snapped = false
  private static let mid = 50

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    useSystemTrack()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    useSystemTrack()
  }

  override var minValue: Double {
    didSet {
      syncNeutral()
      onVisualStateChanged?()
    }
  }

  override var maxValue: Double {
    didSet { onVisualStateChanged?() }
  }

  override var doubleValue: Double {
    didSet { onVisualStateChanged?() }
  }

  override var integerValue: Int {
    didSet { onVisualStateChanged?() }
  }

  // Tick marks would leave the track untinted. Primary prominence keeps the accent fill.
  private func useSystemTrack() {
    if #available(macOS 26.0, *) {
      numberOfTickMarks = 3
      tickMarkPosition = .below
      allowsTickMarkValuesOnly = false
      tintProminence = .primary
      syncNeutral()
    } else {
      cell = AccentSliderCell()
    }
    applyBarFill()
  }

  var barFill: NSColor = .controlAccentColor {
    didSet { applyBarFill() }
  }

  override var isEnabled: Bool {
    didSet { applyBarFill() }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      if #available(macOS 26.0, *) {
        tintProminence = .primary
        syncNeutral()
      }
      applyBarFill()
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyBarFill()
  }

  // A disabled bar stays gray. An enabled bar uses the Settings color.
  private func applyBarFill() {
    if #available(macOS 26.0, *) {
      trackFillColor = isEnabled ? barFill : .tertiaryLabelColor
    } else if let accent = cell as? AccentSliderCell {
      accent.fillColor = barFill
    }
    needsDisplay = true
    onVisualStateChanged?()
  }

  private func syncNeutral() {
    if #available(macOS 26.0, *) {
      neutralValue = minValue
    }
  }

  override var intrinsicContentSize: NSSize {
    var size = super.intrinsicContentSize
    if #available(macOS 26.0, *) {
      return size
    }
    if !isVertical {
      size.height += AccentSliderCell.tickRoom
    }
    return size
  }

  // Live warmth while the bead is held needs commitsOnRelease = false so every
  // continuous action applies. Release-only sliders (Ramp Max) keep the gate.
  private var trackingMouse = false
  var shouldCommit: Bool {
    if commitsOnRelease {
      return releasing || !trackingMouse
    }
    return true
  }

  // Release (mouse up or the post-tracking send) or an arrow key: apply in full.
  // Anything else is a live drag tick.
  var isSettling: Bool {
    if releasing { return true }
    guard let type = NSApp.currentEvent?.type else { return true }
    return type != .leftMouseDown && type != .leftMouseDragged
  }

  // Magnet with hysteresis while dragging: catch the thumb near mid, hold it
  // at mid until the pointer pulls clearly away (shouldStaySnapped). AppKit
  // sets the raw pointer value before each action, so integerValue is raw here.
  // Continuous commit (Color temperature) applies each action; release-only
  // sliders fire once on mouse up. Arrow keys step freely so they can leave mid.
  func snapToMid() -> Int {
    let mid = ReleaseSlider.mid
    if NSApp.currentEvent?.type == .keyDown || !trackingMouse {
      snapped = false
      return integerValue
    }
    if !releasing {
      snapped = shouldStaySnapped(raw: integerValue, snapped: snapped, mid: mid)
    }
    if snapped, integerValue != mid {
      integerValue = mid
    }
    return integerValue
  }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    snapped = false
    trackingMouse = true
    onTrackingChanged?(true)
    super.mouseDown(with: event)
    trackingMouse = false
    onVisualStateChanged?()
    onTrackingChanged?(false)
    defer { snapped = false }
    if !commitsOnRelease && NSApp.currentEvent?.type == .leftMouseUp {
      return
    }
    releasing = true
    sendAction(action, to: target)
    releasing = false
    onVisualStateChanged?()
  }
}

// Renders a MenuSnapshot and emits intents. Title and warmth slider, then
// Max, Schedule, and Appearance, each of which opens and closes.
@MainActor
final class MenuPanel: NSView {
  var onIntent: @MainActor (MenuIntent) -> Void = { _ in }

  private let nightTitle = NSTextField(labelWithString: "Warmth")
  private let currentSlider = ReleaseSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
  private let currentValue = NSTextField(labelWithString: "0%")
  private let message = NSTextField(wrappingLabelWithString: "")
  private let offRow: ScheduleRow
  private let customRow: ScheduleRow
  private let sunsetRow: ScheduleRow
  private let turnOnPicker = NSDatePicker()
  private let turnOffPicker = NSDatePicker()
  private let maxSlider = ReleaseSlider(value: Double(WarmthConstants.sliderMidpoint), minValue: 1, maxValue: 100, target: nil, action: nil)
  private lazy var maxSliderHost = HoverSliderContainer(slider: maxSlider)
  private var maxBarRow: NSView?
  private let maxValue = NSTextField(labelWithString: "—")
  private let proBadge = ProBadge(frame: .zero)
  private let scheduleHeader: SectionHeader
  private let scheduleBody = NSStackView()
  private let scheduleDisclosure: DisclosureBody
  private let customHoursBody = NSStackView()
  private let customHoursDisclosure: DisclosureBody
  private let rampHeader: SectionHeader
  private let rampBody = NSStackView()
  private let rampDisclosure: DisclosureBody
  private let fullName = NSTextField(labelWithString: "Full at")
  private let fullPicker = NSDatePicker()
  private let pauseLabel = NSTextField(labelWithString: "Pause")
  private let pauseHourButton = NSButton(title: "1 hr", target: nil, action: nil)
  private let pauseTomorrowButton = NSButton(title: "Tomorrow", target: nil, action: nil)
  private let resumeButton = NSButton(title: "Resume", target: nil, action: nil)
  private var pauseRow: NSStackView?
  private let appearanceHeader: SectionHeader
  private let appearanceBody = NSStackView()
  private let appearanceDisclosure: DisclosureBody
  private let darkButton = MenuActionButton(title: "", target: nil, action: nil)
  private let toneButton = MenuActionButton(title: "", target: nil, action: nil)
  private var snapshot = MenuSnapshot.unavailable
  private var rendering = false
  private var stack: NSStackView?
  private var customHoursOpen = false
  private var dragStartMax: Int?
  private var dragPeak: Int?
  private var draggingCurrent = false
  private var lastHourCycle24: Bool?

  private static let appearanceSymbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
  private static let darkModeSymbol: NSImage? = {
    let image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)?
      .withSymbolConfiguration(appearanceSymbolConfig)
    image?.isTemplate = true
    return image
  }()
  private static let trueToneSymbol: NSImage? = {
    let image = NSImage(systemSymbolName: "lightspectrum.horizontal", accessibilityDescription: nil)?
      .withSymbolConfiguration(appearanceSymbolConfig)
    image?.isTemplate = true
    return image
  }()

  func endDrag() {
    draggingCurrent = false
    dragStartMax = nil
    dragPeak = nil
  }

  override init(frame frameRect: NSRect) {
    offRow = ScheduleRow(title: "Off", symbol: "sun.max", showsChevron: false)
    customRow = ScheduleRow(title: "Custom", symbol: "clock", showsChevron: true)
    sunsetRow = ScheduleRow(title: "Sunset to Sunrise", symbol: "sun.horizon", showsChevron: false)
    scheduleHeader = SectionHeader(title: "Schedule", badge: nil)
    rampHeader = SectionHeader(title: "Max", badge: proBadge, value: maxValue)
    appearanceHeader = SectionHeader(title: "Appearance", badge: nil)
    scheduleDisclosure = DisclosureBody(content: scheduleBody)
    customHoursDisclosure = DisclosureBody(content: customHoursBody)
    rampDisclosure = DisclosureBody(content: rampBody)
    appearanceDisclosure = DisclosureBody(content: appearanceBody)
    super.init(frame: NSRect(x: 0, y: 0, width: MenuLayout.width, height: 280))
    wire()
    assemble()
  }

  required init?(coder: NSCoder) {
    offRow = ScheduleRow(title: "Off", symbol: "sun.max", showsChevron: false)
    customRow = ScheduleRow(title: "Custom", symbol: "clock", showsChevron: true)
    sunsetRow = ScheduleRow(title: "Sunset to Sunrise", symbol: "sun.horizon", showsChevron: false)
    scheduleHeader = SectionHeader(title: "Schedule", badge: nil)
    rampHeader = SectionHeader(title: "Max", badge: proBadge, value: maxValue)
    appearanceHeader = SectionHeader(title: "Appearance", badge: nil)
    scheduleDisclosure = DisclosureBody(content: scheduleBody)
    customHoursDisclosure = DisclosureBody(content: customHoursBody)
    rampDisclosure = DisclosureBody(content: rampBody)
    appearanceDisclosure = DisclosureBody(content: appearanceBody)
    super.init(coder: coder)
    wire()
    assemble()
  }

  func render(_ snapshot: MenuSnapshot) {
    rendering = true
    defer {
      fit()
      rendering = false
    }
    self.snapshot = snapshot
    nightTitle.stringValue = menuHeaderTitle(rampLicensed: snapshot.rampLicensed)
    applyHourCycle()
    let fill = barFillColor(barTint())
    currentSlider.barFill = fill
    maxSlider.barFill = fill
    showWarmth(snapshot.warmth)
    showSchedule(snapshot)
    showRamp(snapshot)
    showAppearance(snapshot)
    syncSection(scheduleHeader, body: scheduleDisclosure, collapsed: snapshot.collapsed.contains(.schedule))
    syncSection(rampHeader, body: rampDisclosure, collapsed: snapshot.collapsed.contains(.ramp))
    syncSection(appearanceHeader, body: appearanceDisclosure, collapsed: snapshot.collapsed.contains(.appearance))
  }

  private func wire() {
    currentSlider.target = self
    currentSlider.action = #selector(currentChanged(_:))
    currentSlider.isContinuous = true
    currentSlider.commitsOnRelease = false
    currentSlider.setAccessibilityLabel("Color temperature")

    maxSlider.target = self
    maxSlider.action = #selector(maxChanged(_:))
    maxSlider.isContinuous = true
    maxSlider.commitsOnRelease = true
    maxSlider.setAccessibilityLabel("Max")

    configureClock(fullPicker, label: "Full at", action: #selector(fullAtChanged(_:)))
    configureClock(turnOnPicker, label: "Turn On", action: #selector(customHoursChanged(_:)))
    configureClock(turnOffPicker, label: "Turn Off", action: #selector(customHoursChanged(_:)))

    for (btn, sel, acc) in [
      (pauseHourButton, #selector(pauseOneHourClicked(_:)), "Pause ramp for 1 hour"),
      (pauseTomorrowButton, #selector(pauseTomorrowClicked(_:)), "Pause ramp until tomorrow"),
      (resumeButton, #selector(resumePauseClicked(_:)), "Resume ramp"),
    ] {
      btn.bezelStyle = .rounded
      btn.controlSize = .small
      btn.target = self
      btn.action = sel
      btn.setAccessibilityLabel(acc)
      btn.setContentHuggingPriority(.required, for: .horizontal)
    }
    resumeButton.bezelColor = .controlAccentColor

    darkButton.target = self
    darkButton.action = #selector(darkClicked(_:))
    toneButton.target = self
    toneButton.action = #selector(toneClicked(_:))
    styleAppearanceButton(darkButton)
    styleAppearanceButton(toneButton)

    offRow.onClick = { [weak self] in self?.choose(.off) }
    customRow.onClick = { [weak self] in self?.choose(.custom) }
    sunsetRow.onClick = { [weak self] in self?.choose(.sunsetToSunrise) }
    scheduleHeader.onToggle = { [weak self] in
      self?.onIntent(.toggle(.schedule))
    }
    rampHeader.onToggle = { [weak self] in
      self?.onIntent(.toggle(.ramp))
    }
    appearanceHeader.onToggle = { [weak self] in
      self?.onIntent(.toggle(.appearance))
    }
  }

  private func assemble() {
    nightTitle.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    nightTitle.textColor = .labelColor
    message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    message.textColor = .secondaryLabelColor
    message.preferredMaxLayoutWidth = MenuLayout.content
    message.maximumNumberOfLines = 3
    message.isHidden = true
    let titleRow = titleValueRow(title: nightTitle, value: currentValue)
    let currentRow = colorTemperatureRow(slider: currentSlider)

    fillStack(scheduleBody, views: [offRow, customRow, customHoursDisclosure, sunsetRow], spacing: 0)
    scheduleBody.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 0, right: 0)
    let turnOn = clockRow(title: "Turn On", picker: turnOnPicker)
    let turnOff = clockRow(title: "Turn Off", picker: turnOffPicker)
    fillStack(customHoursBody, views: [turnOn, turnOff], spacing: 4)
    customHoursBody.edgeInsets = NSEdgeInsets(top: 2, left: 36, bottom: 4, right: 0)
    let night = verticalStack([titleRow, message, currentRow], spacing: 8)
    let schedule = verticalStack([scheduleHeader, scheduleDisclosure], spacing: 0)

    let maxLessIcon = symbolIcon("sun.max")
    let maxMoreIcon = symbolIcon("sun.horizon.fill")
    maxLessIcon.setContentHuggingPriority(.required, for: .horizontal)
    maxMoreIcon.setContentHuggingPriority(.required, for: .horizontal)
    maxSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
    maxSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    maxSliderHost.setContentHuggingPriority(.defaultLow, for: .horizontal)
    maxSliderHost.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let maxRow = NSStackView(views: [maxLessIcon, maxSliderHost, maxMoreIcon])
    maxRow.orientation = .horizontal
    maxRow.alignment = .centerY
    maxRow.distribution = .fill
    maxRow.spacing = 8
    maxRow.translatesAutoresizingMaskIntoConstraints = false
    maxRow.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true
    maxBarRow = maxRow
    fullName.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    fullName.setContentHuggingPriority(.required, for: .horizontal)
    let fullRow = NSStackView(views: [fullName, fullPicker])
    fullRow.orientation = .horizontal
    fullRow.alignment = .centerY
    fullRow.spacing = 8
    fullRow.translatesAutoresizingMaskIntoConstraints = false
    fullRow.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true

    pauseLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    pauseLabel.textColor = .secondaryLabelColor
    pauseLabel.lineBreakMode = .byTruncatingTail
    pauseLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
    pauseLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let pauseBar = NSStackView(views: [pauseLabel, pauseHourButton, pauseTomorrowButton, resumeButton])
    pauseBar.orientation = .horizontal
    pauseBar.alignment = .centerY
    pauseBar.spacing = 6
    pauseBar.detachesHiddenViews = true
    pauseBar.translatesAutoresizingMaskIntoConstraints = false
    pauseBar.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true
    pauseRow = pauseBar

    fillStack(rampBody, views: [maxRow, fullRow, pauseBar], spacing: 8)
    rampBody.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 2, right: 0)
    rampBody.setCustomSpacing(10, after: maxRow)
    let ramp = verticalStack([rampHeader, rampDisclosure], spacing: 0)

    fillStack(appearanceBody, views: [darkButton, toneButton], spacing: 6)
    appearanceBody.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 0, right: 0)
    let appearance = verticalStack([appearanceHeader, appearanceDisclosure], spacing: 0)

    let hairlineA = MenuHairline(frame: .zero)
    let hairlineB = MenuHairline(frame: .zero)
    let hairlineC = MenuHairline(frame: .zero)
    for line in [hairlineA, hairlineB, hairlineC] {
      line.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true
      line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    }
    let stack = verticalStack([night, hairlineA, ramp, hairlineB, schedule, hairlineC, appearance], spacing: 10)
    stack.edgeInsets = NSEdgeInsets(top: 10, left: MenuLayout.margin, bottom: 4, right: MenuLayout.margin)
    self.stack = stack
    addSubview(stack)
    let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor)
    bottom.priority = .init(999)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: MenuLayout.width),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      bottom,
    ])
  }

  private func showWarmth(_ reading: WarmthReading) {
    let state = sliderState(for: reading)
    currentSlider.isEnabled = state.isEnabled
    // A live drag owns the bead and the title percent until release.
    guard !draggingCurrent else { return }
    switch reading {
    case .on(let warmth):
      currentValue.stringValue = "\(warmth.percent)%"
      currentSlider.setAccessibilityValueDescription("\(warmth.percent)%")
      message.isHidden = true
    case .off:
      currentValue.stringValue = "Off"
      currentSlider.setAccessibilityValueDescription("Off")
      message.isHidden = true
    case .unreadable, .unavailable:
      currentValue.stringValue = "—"
      currentSlider.setAccessibilityValueDescription("Unavailable")
      message.stringValue = menuTitle(for: reading)
      message.isHidden = false
    }
    if let value = state.value, currentSlider.integerValue != value {
      currentSlider.integerValue = value
    }
  }

  private func showSchedule(_ snapshot: MenuSnapshot) {
    if snapshot.schedule != .custom {
      customHoursOpen = false
    }
    let hoursOpen = customHoursOpen && snapshot.schedule == .custom
    offRow.show(selected: snapshot.schedule == .off, detail: "", hoursOpen: false)
    customRow.show(
      selected: snapshot.schedule == .custom,
      detail: hoursDetail(snapshot.customHours),
      hoursOpen: hoursOpen
    )
    let sunDetail: String
    if let sun = snapshot.sunWindow,
      let from = clockString(sun.start.c),
      let to = clockString(sun.end.c),
      !from.isEmpty, !to.isEmpty
    {
      sunDetail = "\(from) – \(to)"
    } else {
      sunDetail = ""
    }
    sunsetRow.show(selected: snapshot.schedule == .sunsetToSunrise, detail: sunDetail, hoursOpen: false)
    showClock(turnOnPicker, minute: snapshot.customHours?.from ?? 22 * 60)
    showClock(turnOffPicker, minute: snapshot.customHours?.to ?? 7 * 60)
    syncCustomHours(open: hoursOpen)
  }

  private func showRamp(_ snapshot: MenuSnapshot) {
    let controls = rampControls(licensed: snapshot.rampLicensed, schedule: snapshot.schedule)
    proBadge.isHidden = !controls.showsPro
    let display = maxSliderDisplay(saved: snapshot.maxPercent, warmth: snapshot.warmth)
    maxSlider.isEnabled = controls.maxEnabled
    maxBarRow?.alphaValue = controls.maxEnabled ? 1 : 0.4
    if dragPeak == nil {
      if maxSlider.integerValue != display.value {
        maxSlider.integerValue = display.value
      }
      maxValue.stringValue = display.text
      maxSlider.setAccessibilityValueDescription(display.text)
    }
    maxValue.textColor = controls.maxEnabled ? .labelColor : .tertiaryLabelColor

    fullPicker.isEnabled = controls.fullAtEnabled
    fullPicker.alphaValue = controls.fullAtEnabled ? 1 : 0.4
    fullName.textColor = controls.fullAtEnabled ? .secondaryLabelColor : .tertiaryLabelColor
    let shown = snapshot.fullAtMinute ?? minute(of: Date())
    if pickerMinute(of: fullPicker.dateValue) != shown, let date = pickerDate(minute: shown) {
      fullPicker.dateValue = date
    }

    let showPause = controls.fullAtEnabled
    pauseRow?.isHidden = !showPause
    if showPause {
      if let until = snapshot.pausedUntil {
        let clock = clockString(Int32(minute(of: until))) ?? "later"
        pauseLabel.stringValue = "Paused until \(clock)"
        pauseLabel.textColor = .controlAccentColor
        pauseHourButton.isHidden = true
        pauseTomorrowButton.isHidden = true
        resumeButton.isHidden = false
      } else {
        pauseLabel.stringValue = "Pause ramp"
        pauseLabel.textColor = .secondaryLabelColor
        pauseHourButton.isHidden = false
        pauseTomorrowButton.isHidden = false
        resumeButton.isHidden = true
      }
    }
    rampDisclosure.fitToContent()
  }

  private func showAppearance(_ snapshot: MenuSnapshot) {
    styleCheck(darkButton, title: "Dark mode", image: Self.darkModeSymbol, on: snapshot.darkModeOn)
    if let tone = snapshot.trueTone {
      if toneButton.superview == nil {
        appearanceBody.addArrangedSubview(toneButton)
      }
      toneButton.isHidden = false
      styleCheck(toneButton, title: "True Tone", image: Self.trueToneSymbol, on: tone)
    } else {
      toneButton.isHidden = true
      toneButton.removeFromSuperview()
    }
  }

  private func fit() {
    // The stack's fitting size includes the section insets. The panel frame
    // is what the menu item uses as its height.
    let measured = stack ?? self
    var size = measured.fittingSize
    if size.width < MenuLayout.width {
      size.width = MenuLayout.width
    }
    if size.height < 40 {
      size.height = 240
    }
    let resized = frame.size != size
    frame = NSRect(origin: .zero, size: size)
    if resized, window != nil {
      enclosingMenuItem?.menu?.update()
    }
  }

  private func relayoutMenu() {
    fit()
    enclosingMenuItem?.menu?.update()
  }

  private func syncSection(_ header: SectionHeader, body: DisclosureBody, collapsed: Bool) {
    let toggled = header.isCollapsed != collapsed
    header.setCollapsed(collapsed)
    body.setCollapsed(collapsed, animated: toggled && window != nil) { [weak self] in
      self?.relayoutMenu()
    }
  }

  private func syncCustomHours(open: Bool) {
    let collapsed = !open
    let toggled = customHoursDisclosure.isCollapsed != collapsed
    customHoursDisclosure.setCollapsed(collapsed, animated: toggled && window != nil) { [weak self] in
      self?.followScheduleHeight()
    }
  }

  private func followScheduleHeight() {
    scheduleDisclosure.fitToContent()
    relayoutMenu()
  }

  private func styleAppearanceButton(_ button: NSButton) {
    button.bezelStyle = .recessed
    button.isBordered = false
    button.setButtonType(.momentaryChange)
    button.imagePosition = .imageLeading
    button.alignment = .left
    button.font = .systemFont(ofSize: NSFont.systemFontSize)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true
    button.heightAnchor.constraint(equalToConstant: 30).isActive = true
  }

  private func styleCheck(_ button: MenuActionButton, title: String, image: NSImage?, on: Bool) {
    let color: NSColor = on ? .controlAccentColor : .labelColor
    button.setAccessibilityValue(on ? "On" : "Off")
    button.setStyle(title: title, image: image, color: color)
  }

  // [Night Shift] ........ [64%]
  private func titleValueRow(title: NSTextField, value: NSTextField) -> NSStackView {
    title.setContentHuggingPriority(.defaultLow, for: .horizontal)
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    value.textColor = .secondaryLabelColor
    value.alignment = .right
    value.setContentHuggingPriority(.required, for: .horizontal)
    let row = NSStackView(views: [title, value])
    row.orientation = .horizontal
    row.alignment = .firstBaseline
    row.distribution = .fill
    row.translatesAutoresizingMaskIntoConstraints = false
    row.widthAnchor.constraint(equalToConstant: MenuLayout.content).isActive = true
    return row
  }

  // Less Warm and More Warm sit under the system slider. The icons are the
  // day sun and the sun on the horizon. The knob stays the system slider.
  private func colorTemperatureRow(slider: ReleaseSlider) -> NSView {
    let lessIcon = symbolIcon("sun.max")
    let moreIcon = symbolIcon("sun.horizon.fill")
    lessIcon.setContentHuggingPriority(.required, for: .horizontal)
    moreIcon.setContentHuggingPriority(.required, for: .horizontal)
    slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
    slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let sliderHost = HoverSliderContainer(slider: slider)
    sliderHost.setContentHuggingPriority(.defaultLow, for: .horizontal)
    sliderHost.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let track = NSStackView(views: [lessIcon, sliderHost, moreIcon])
    track.orientation = .horizontal
    track.alignment = .centerY
    track.distribution = .fill
    track.spacing = 8
    track.translatesAutoresizingMaskIntoConstraints = false

    let less = NSTextField(labelWithString: "Less Warm")
    less.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    less.textColor = .secondaryLabelColor
    let more = NSTextField(labelWithString: "More Warm")
    more.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    more.textColor = .secondaryLabelColor
    more.alignment = .right
    let under = NSStackView(views: [less, more])
    under.orientation = .horizontal
    under.distribution = .fillEqually
    under.alignment = .firstBaseline
    under.spacing = 8
    under.translatesAutoresizingMaskIntoConstraints = false

    let column = NSView()
    column.translatesAutoresizingMaskIntoConstraints = false
    column.addSubview(track)
    column.addSubview(under)
    NSLayoutConstraint.activate([
      column.widthAnchor.constraint(equalToConstant: MenuLayout.content),
      track.leadingAnchor.constraint(equalTo: column.leadingAnchor),
      track.trailingAnchor.constraint(equalTo: column.trailingAnchor),
      track.topAnchor.constraint(equalTo: column.topAnchor),
      under.leadingAnchor.constraint(equalTo: slider.leadingAnchor),
      under.trailingAnchor.constraint(equalTo: slider.trailingAnchor),
      under.topAnchor.constraint(equalTo: track.bottomAnchor, constant: 2),
      under.bottomAnchor.constraint(equalTo: column.bottomAnchor),
    ])
    return column
  }

  private func symbolIcon(_ name: String) -> NSImageView {
    let view = NSImageView()
    let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(config)
    image?.isTemplate = true
    view.image = image
    view.contentTintColor = .secondaryLabelColor
    view.imageScaling = .scaleProportionallyDown
    view.translatesAutoresizingMaskIntoConstraints = false
    view.setAccessibilityElement(false)
    NSLayoutConstraint.activate([
      view.widthAnchor.constraint(equalToConstant: 18),
      view.heightAnchor.constraint(equalToConstant: 18),
    ])
    return view
  }

  private func clockRow(title: String, picker: NSDatePicker) -> NSStackView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    label.setContentHuggingPriority(.required, for: .horizontal)
    let row = NSStackView(views: [label, picker])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    return row
  }

  private func configureClock(_ picker: NSDatePicker, label: String, action: Selector) {
    picker.datePickerStyle = .textFieldAndStepper
    picker.datePickerElements = .hourMinute
    picker.datePickerMode = .single
    picker.isBezeled = true
    let calendar = pickerCalendar()
    picker.calendar = calendar
    picker.timeZone = calendar.timeZone
    picker.dateValue = pickerReferenceDay
    picker.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    picker.target = self
    picker.action = action
    picker.setAccessibilityLabel(label)
  }

  private func applyHourCycle() {
    let is24 = hourCycleIs24()
    guard lastHourCycle24 != is24 else { return }
    lastHourCycle24 = is24
    let locale = WarmthConstants.clockLocale(is24Hour: is24)
    fullPicker.locale = locale
    turnOnPicker.locale = locale
    turnOffPicker.locale = locale
  }

  private func showClock(_ picker: NSDatePicker, minute value: Int) {
    guard pickerMinute(of: picker.dateValue) != value, let date = pickerDate(minute: value) else { return }
    picker.dateValue = date
  }

  private func hoursDetail(_ hours: CustomHours?) -> String {
    guard let hours else { return "" }
    let from = clockString(Int32(hours.from)) ?? ""
    let to = clockString(Int32(hours.to)) ?? ""
    guard !from.isEmpty, !to.isEmpty else { return "" }
    return "\(from) – \(to)"
  }

  private func verticalStack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let stack = NSStackView(views: views)
    styleStack(stack, spacing: spacing)
    return stack
  }

  private func fillStack(_ stack: NSStackView, views: [NSView], spacing: CGFloat) {
    styleStack(stack, spacing: spacing)
    for view in views {
      stack.addArrangedSubview(view)
    }
  }

  private func styleStack(_ stack: NSStackView, spacing: CGFloat) {
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    stack.detachesHiddenViews = true
    stack.translatesAutoresizingMaskIntoConstraints = false
  }

  @objc private func currentChanged(_ sender: NSSlider) {
    guard let slider = sender as? ReleaseSlider else { return }
    let value = slider.snapToMid()
    let label = value == 0 ? "Off" : "\(value)%"
    currentValue.stringValue = label
    currentSlider.setAccessibilityValueDescription(label)
    guard !rendering, slider.shouldCommit, let warmth = Warmth(value) else { return }
    let enabled = rampControls(licensed: snapshot.rampLicensed, schedule: snapshot.schedule).maxEnabled
    if slider.isSettling {
      draggingCurrent = false
      let raised = raisedMax(for: value, enabled: enabled)
      dragStartMax = nil
      dragPeak = nil
      if let raised {
        onIntent(.setWarmthAndMax(warmth, max: raised))
      } else {
        onIntent(.setWarmth(warmth))
      }
      return
    }
    draggingCurrent = true
    if enabled {
      previewRaisedMax(value)
    }
    onIntent(.stageWarmth(warmth))
  }

  func previewWarmth(_ percent: Int) {
    rendering = true
    currentSlider.integerValue = percent
    let label = percent == 0 ? "Off" : "\(percent)%"
    currentValue.stringValue = label
    currentSlider.setAccessibilityValueDescription(label)
    rendering = false
  }

  // The screen can follow the bead. Max is only written on release, because a
  // committed max write waits for the mouse button to come up.
  private func previewRaisedMax(_ warmth: Int) {
    guard snapshot.maxPercent > 0 else { return }
    if dragStartMax == nil {
      let display = maxSliderDisplay(saved: snapshot.maxPercent, warmth: snapshot.warmth)
      dragStartMax = display.value
      dragPeak = display.value
    }
    let peak = maxFollowingWarmth(max: dragPeak ?? warmth, warmth: warmth)
    guard let dragPeak, peak != dragPeak else { return }
    self.dragPeak = peak
    rendering = true
    maxSlider.integerValue = peak
    rendering = false
    maxValue.stringValue = "\(peak)%"
    maxSlider.setAccessibilityValueDescription("\(peak)%")
    maxValue.textColor = .labelColor
  }

  private func raisedMax(for warmth: Int, enabled: Bool) -> Int? {
    guard enabled, snapshot.maxPercent > 0 else { return nil }
    let start: Int
    let peak: Int
    if let dragStartMax, let dragPeak {
      start = dragStartMax
      peak = maxFollowingWarmth(max: dragPeak, warmth: warmth)
    } else {
      let display = maxSliderDisplay(saved: snapshot.maxPercent, warmth: snapshot.warmth)
      start = display.value
      peak = maxFollowingWarmth(max: display.value, warmth: warmth)
    }
    return peak > start ? peak : nil
  }

  private func choose(_ mode: ScheduleMode) {
    guard !rendering else { return }
    if mode == .custom, snapshot.schedule == .custom {
      customHoursOpen.toggle()
      render(snapshot)
      return
    }
    customHoursOpen = mode == .custom
    onIntent(.setSchedule(mode))
  }

  @objc private func maxChanged(_ sender: NSSlider) {
    guard let slider = sender as? ReleaseSlider else { return }
    let value = slider.snapToMid()
    maxValue.stringValue = "\(value)%"
    maxSlider.setAccessibilityValueDescription("\(value)%")
    guard !rendering, slider.shouldCommit else { return }
    let controls = rampControls(licensed: snapshot.rampLicensed, schedule: snapshot.schedule)
    guard controls.maxEnabled else { return }
    onIntent(.setMax(value))
  }

  @objc private func fullAtChanged(_ sender: NSDatePicker) {
    guard !rendering else { return }
    onIntent(.setFullAt(pickerMinute(of: sender.dateValue)))
  }

  @objc private func pauseOneHourClicked(_ sender: NSButton) {
    guard !rendering else { return }
    onIntent(.pauseRamp(.oneHour))
  }

  @objc private func pauseTomorrowClicked(_ sender: NSButton) {
    guard !rendering else { return }
    onIntent(.pauseRamp(.untilTomorrow))
  }

  @objc private func resumePauseClicked(_ sender: NSButton) {
    guard !rendering else { return }
    onIntent(.resumeRamp)
  }

  @objc private func customHoursChanged(_ sender: NSDatePicker) {
    guard sender === turnOnPicker || sender === turnOffPicker else { return }
    commitCustomHours()
  }

  private func commitCustomHours() {
    guard !rendering else { return }
    onIntent(.setCustomHours(from: pickerMinute(of: turnOnPicker.dateValue), to: pickerMinute(of: turnOffPicker.dateValue)))
  }

  @objc private func darkClicked(_ sender: NSButton) {
    guard !rendering else { return }
    onIntent(.setDarkMode(!snapshot.darkModeOn))
  }

  @objc private func toneClicked(_ sender: NSButton) {
    guard !rendering, let tone = snapshot.trueTone else { return }
    onIntent(.setTrueTone(!tone))
  }
}
