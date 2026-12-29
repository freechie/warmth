import AppKit
import QuartzCore

@MainActor
final class SectionHeader: MenuHitControl {
  let titleField: NSTextField
  private let chevron = NSImageView()
  var onToggle: @MainActor () -> Void = {}
  private(set) var isCollapsed = false

  init(title: String, badge: NSView?, value: NSTextField? = nil) {
    titleField = NSTextField(labelWithString: title)
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    titleField.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
    titleField.textColor = .labelColor
    titleField.lineBreakMode = .byTruncatingTail
    titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    var symbol = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
    let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
    symbol = symbol?.withSymbolConfiguration(config)
    symbol?.isTemplate = true
    chevron.image = symbol
    chevron.contentTintColor = .secondaryLabelColor
    chevron.imageScaling = .scaleProportionallyDown
    chevron.frame = NSRect(x: 0, y: 0, width: 12, height: 12)
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(chevron)
    box.widthAnchor.constraint(equalToConstant: 12).isActive = true
    box.heightAnchor.constraint(equalToConstant: 12).isActive = true

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

    var views: [NSView] = [titleField]
    if let badge {
      views.append(badge)
    }
    views.append(spacer)
    if let value {
      value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
      value.alignment = .right
      value.setContentHuggingPriority(.required, for: .horizontal)
      views.append(value)
    }
    views.append(box)
    let row = NSStackView(views: views)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 6
    row.detachesHiddenViews = true
    row.translatesAutoresizingMaskIntoConstraints = false
    if badge != nil {
      row.setCustomSpacing(8, after: titleField)
    }
    addSubview(row)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: MenuLayout.content),
      row.leadingAnchor.constraint(equalTo: leadingAnchor),
      row.trailingAnchor.constraint(equalTo: trailingAnchor),
      row.topAnchor.constraint(equalTo: topAnchor),
      row.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setCollapsed(false)
  }

  required init?(coder: NSCoder) {
    titleField = NSTextField(labelWithString: "")
    super.init(coder: coder)
  }

  func setCollapsed(_ collapsed: Bool) {
    isCollapsed = collapsed
    chevron.frameCenterRotation = collapsed ? 0 : -90
    setAccessibilityLabel("\(titleField.stringValue), \(collapsed ? "collapsed" : "expanded")")
  }

  override func menuClick() {
    onToggle()
  }

  override func accessibilityPerformPress() -> Bool {
    onToggle()
    return true
  }
}

// Clips a section body and animates its height. isHidden would drop the view
// immediately, and a timer on the default mode does not fire while the menu is
// tracking, so the height change runs on the common run loop.
@MainActor
final class DisclosureBody: NSView {
  let content: NSStackView
  private var heightConstraint: NSLayoutConstraint!
  private var pump: Timer?
  private var animatingFrom: CGFloat = 0
  private var animatingTo: CGFloat = 0
  private var animatingStart: TimeInterval = 0
  private var relayout: (@MainActor () -> Void)?
  private(set) var isCollapsed = false

  init(content: NSStackView) {
    self.content = content
    super.init(frame: .zero)
    install()
  }

  required init?(coder: NSCoder) {
    content = NSStackView()
    super.init(coder: coder)
    install()
  }

  func setCollapsed(_ collapsed: Bool, animated: Bool, relayout: @escaping @MainActor () -> Void) {
    if pump != nil, isCollapsed == collapsed {
      return
    }
    pump?.invalidate()
    pump = nil
    isCollapsed = collapsed
    content.setAccessibilityHidden(collapsed)
    self.relayout = relayout
    let target: CGFloat = collapsed ? 0 : measuredHeight()
    let delta = abs(heightConstraint.constant - target)
    guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil, delta > 0.5 else {
      heightConstraint.constant = target
      self.relayout = nil
      return
    }
    animatingFrom = heightConstraint.constant
    animatingTo = target
    animatingStart = CACurrentMediaTime()
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
      guard let self else {
        timer.invalidate()
        return
      }
      MainActor.assumeIsolated {
        self.stepAnimation()
      }
    }
    pump = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window == nil, pump != nil else { return }
    pump?.invalidate()
    pump = nil
    heightConstraint.constant = animatingTo
    relayout = nil
  }

  @objc private func stepAnimation() {
    let elapsed = CACurrentMediaTime() - animatingStart
    let t = min(1, max(0, elapsed / 0.28))
    let eased = t * t * (3 - 2 * t)
    heightConstraint.constant = animatingFrom + (animatingTo - animatingFrom) * eased
    relayout?()
    guard t >= 1 else { return }
    pump?.invalidate()
    pump = nil
    relayout = nil
  }

  private func install() {
    translatesAutoresizingMaskIntoConstraints = false
    clipsToBounds = true
    content.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: MenuLayout.content),
      content.leadingAnchor.constraint(equalTo: leadingAnchor),
      content.trailingAnchor.constraint(equalTo: trailingAnchor),
      content.topAnchor.constraint(equalTo: topAnchor),
      heightConstraint,
    ])
  }

  // An open section hugs its content. A collapse already in progress is left
  // alone, so a nested disclosure can grow without reopening the section.
  func fitToContent() {
    guard !isCollapsed, pump == nil else { return }
    let target = measuredHeight()
    guard abs(heightConstraint.constant - target) > 0.5 else { return }
    heightConstraint.constant = target
  }

  private func measuredHeight() -> CGFloat {
    return max(0, content.fittingSize.height)
  }
}

@MainActor
final class SymbolWell: NSView {
  private let imageView = NSImageView()

  init(symbol: String) {
    super.init(frame: .zero)
    wantsLayer = true
    translatesAutoresizingMaskIntoConstraints = false
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.imageScaling = .scaleProportionallyDown
    imageView.setAccessibilityElement(false)
    addSubview(imageView)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: 22),
      heightAnchor.constraint(equalToConstant: 22),
      imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
      imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
      imageView.widthAnchor.constraint(equalToConstant: 14),
      imageView.heightAnchor.constraint(equalToConstant: 14),
    ])
    setSymbol(symbol)
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  func setSymbol(_ name: String) {
    let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(config)
    image?.isTemplate = true
    imageView.image = image
    imageView.contentTintColor = .labelColor
  }

  override var wantsUpdateLayer: Bool { true }

  private var highlighted = false

  func setHighlighted(_ on: Bool) {
    highlighted = on
    imageView.contentTintColor = on ? .alternateSelectedControlTextColor : .labelColor
    needsDisplay = true
  }

  override func updateLayer() {
    super.updateLayer()
    layer?.cornerRadius = 11
    layer?.backgroundColor = (
      highlighted
        ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.2)
        : NSColor.labelColor.withAlphaComponent(0.12)
    ).cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

// One schedule choice. The whole row is the button. Custom can show its hours
// and a chevron; the other rows are a check, an icon, and a title.
@MainActor
final class ScheduleRow: MenuHitControl {
  var onClick: @MainActor () -> Void = {}
  private let titleField: NSTextField
  private let detailField = NSTextField(labelWithString: "")
  private let mark = NSImageView()
  private let well: SymbolWell
  private let chevron: NSImageView?
  private var selected = false
  private var hoverArea: NSTrackingArea?
  private var isHovered = false

  init(title: String, symbol: String, showsChevron: Bool) {
    titleField = NSTextField(labelWithString: title)
    well = SymbolWell(symbol: symbol)
    chevron = showsChevron ? NSImageView() : nil
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    titleField.font = .systemFont(ofSize: NSFont.systemFontSize)
    titleField.lineBreakMode = .byTruncatingTail
    titleField.setContentHuggingPriority(.required, for: .horizontal)
    titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    detailField.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    detailField.textColor = .secondaryLabelColor
    detailField.lineBreakMode = .byTruncatingTail
    detailField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let markConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
    let markImage = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
      .withSymbolConfiguration(markConfig)
    markImage?.isTemplate = true
    mark.image = markImage
    mark.contentTintColor = .labelColor
    mark.imageScaling = .scaleProportionallyDown
    mark.translatesAutoresizingMaskIntoConstraints = false
    let markBox = NSView()
    markBox.translatesAutoresizingMaskIntoConstraints = false
    markBox.addSubview(mark)
    NSLayoutConstraint.activate([
      markBox.widthAnchor.constraint(equalToConstant: 16),
      markBox.heightAnchor.constraint(equalToConstant: 16),
      mark.centerXAnchor.constraint(equalTo: markBox.centerXAnchor),
      mark.centerYAnchor.constraint(equalTo: markBox.centerYAnchor),
      mark.widthAnchor.constraint(equalToConstant: 12),
      mark.heightAnchor.constraint(equalToConstant: 12),
    ])

    var views: [NSView] = [markBox, well, titleField, detailField]
    if let chevron {
      var symbol = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
      symbol = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
      symbol?.isTemplate = true
      chevron.image = symbol
      chevron.contentTintColor = .secondaryLabelColor
      chevron.frame = NSRect(x: 0, y: 0, width: 12, height: 12)
      let box = NSView()
      box.translatesAutoresizingMaskIntoConstraints = false
      box.addSubview(chevron)
      NSLayoutConstraint.activate([
        box.widthAnchor.constraint(equalToConstant: 12),
        box.heightAnchor.constraint(equalToConstant: 12),
      ])
      let spacer = NSView()
      spacer.translatesAutoresizingMaskIntoConstraints = false
      spacer.setContentHuggingPriority(.init(1), for: .horizontal)
      views.append(spacer)
      views.append(box)
    }
    let row = NSStackView(views: views)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.detachesHiddenViews = true
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: MenuLayout.content),
      heightAnchor.constraint(equalToConstant: 30),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    show(selected: false, detail: "", hoursOpen: false)
  }

  required init?(coder: NSCoder) {
    titleField = NSTextField(labelWithString: "")
    well = SymbolWell(symbol: "circle")
    chevron = nil
    super.init(coder: coder)
  }

  func show(selected: Bool, detail: String, hoursOpen: Bool) {
    self.selected = selected
    mark.isHidden = !selected
    let shown = detail.trimmingCharacters(in: .whitespacesAndNewlines)
    detailField.isHidden = shown.isEmpty
    detailField.stringValue = shown
    chevron?.frameCenterRotation = hoursOpen ? -90 : 0
    var label = "\(titleField.stringValue), \(selected ? "selected" : "not selected")"
    if !shown.isEmpty {
      label += ", \(shown)"
    }
    setAccessibilityLabel(label)
    needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea {
      removeTrackingArea(hoverArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    syncHover()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    syncHover()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      isHovered = false
      syncHover()
    }
  }

  private func syncHover() {
    titleField.textColor = isHovered ? .alternateSelectedControlTextColor : .labelColor
    detailField.textColor = isHovered
      ? .alternateSelectedControlTextColor.withAlphaComponent(0.85)
      : .secondaryLabelColor
    mark.contentTintColor = isHovered ? .alternateSelectedControlTextColor : .labelColor
    chevron?.contentTintColor = isHovered ? .alternateSelectedControlTextColor : .secondaryLabelColor
    well.setHighlighted(isHovered)
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    if isHovered {
      NSColor.selectedContentBackgroundColor.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
    } else if selected {
      NSColor.labelColor.withAlphaComponent(0.08).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
  }

  override func menuClick() {
    onClick()
  }

  override func accessibilityPerformPress() -> Bool {
    onClick()
    return true
  }
}
