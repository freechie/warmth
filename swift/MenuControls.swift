import AppKit

enum MenuLayout {
  static let width: CGFloat = 300
  static let margin: CGFloat = 14
  static let content: CGFloat = 272
}

// Text on an accent fill: white, or near-black when the accent is light.
func textOnAccent() -> NSColor {
  guard let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) else {
    return .white
  }
  var r: CGFloat = 0
  var g: CGFloat = 0
  var b: CGFloat = 0
  var a: CGFloat = 0
  accent.getRed(&r, green: &g, blue: &b, alpha: &a)
  let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
  return luma > 0.7 ? NSColor(white: 0, alpha: 0.85) : .white
}

func barFillColor(_ tint: BarTint) -> NSColor {
  switch tint {
  case .accent:
    .controlAccentColor
  case .primary(let primary):
    primary.systemColor
  case .custom(let red, let green, let blue):
    NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
  }
}

extension BarPrimary {
  var systemColor: NSColor {
    switch self {
    case .blue: .systemBlue
    case .purple: .systemPurple
    case .pink: .systemPink
    case .red: .systemRed
    case .orange: .systemOrange
    case .yellow: .systemYellow
    case .green: .systemGreen
    case .graphite: .systemGray
    }
  }

  var title: String {
    switch self {
    case .blue: "Blue"
    case .purple: "Purple"
    case .pink: "Pink"
    case .red: "Red"
    case .orange: "Orange"
    case .yellow: "Yellow"
    case .green: "Green"
    case .graphite: "Graphite"
    }
  }
}

func barTintTitle(_ tint: BarTint) -> String {
  switch tint {
  case .accent: "macOS Accent"
  case .primary(let primary): primary.title
  case .custom: "Custom"
  }
}

func menuBarImage(for tint: BarTint) -> NSImage? {
  let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
    .applying(NSImage.SymbolConfiguration(paletteColors: [barFillColor(tint)]))
  guard let glyph = NSImage(systemSymbolName: "sun.horizon", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) else { return nil }
  let image = NSImage(size: glyph.size, flipped: false) { rect in
    glyph.draw(in: rect)
    return true
  }
  image.accessibilityDescription = "Warmth"
  image.isTemplate = false
  return image
}

// Hand-drawn track for macOS before 26. Tick marks would drop the accent fill,
// so the bar and knob ride up inside a taller slider and the ticks sit below.
// macOS 26 and later use the system slider instead, which has the liquid-glass knob.
final class AccentSliderCell: NSSliderCell {
  static let tickRoom: CGFloat = 8
  var fillColor: NSColor = .controlAccentColor

  override func barRect(flipped: Bool) -> NSRect {
    raised(super.barRect(flipped: flipped), flipped: flipped)
  }

  override func knobRect(flipped: Bool) -> NSRect {
    raised(super.knobRect(flipped: flipped), flipped: flipped)
  }

  private func raised(_ rect: NSRect, flipped: Bool) -> NSRect {
    guard !isVertical, sliderType == .linear else { return rect }
    let lift = AccentSliderCell.tickRoom / 2
    return rect.offsetBy(dx: 0, dy: flipped ? -lift : lift)
  }

  override func drawBar(inside rect: NSRect, flipped: Bool) {
    if isVertical || sliderType != .linear {
      super.drawBar(inside: rect, flipped: flipped)
      return
    }
    let thickness = min(6, controlView?.bounds.height ?? 6)
    let track = NSRect(
      x: rect.minX,
      y: rect.midY - thickness / 2,
      width: rect.width,
      height: thickness
    )
    let radius = thickness / 2
    let trackPath = NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius)
    NSColor.quaternaryLabelColor.setFill()
    trackPath.fill()

    let knob = knobRect(flipped: flipped)
    let end = max(track.minX, min(knob.midX, track.maxX))
    var filled = track
    filled.size.width = end - track.minX
    if filled.width > 0 {
      let fill: NSColor = isEnabled ? fillColor : .tertiaryLabelColor
      NSGraphicsContext.saveGraphicsState()
      trackPath.addClip()
      fill.setFill()
      filled.fill()
      NSGraphicsContext.restoreGraphicsState()
    }

    let rim = NSBezierPath(
      roundedRect: track.insetBy(dx: 0.5, dy: 0.5),
      xRadius: max(0, radius - 0.5),
      yRadius: max(0, radius - 0.5)
    )
    rim.lineWidth = 1
    NSColor.white.withAlphaComponent(0.14).setStroke()
    rim.stroke()

    // Ticks under the bar at the knob travel ends and mid. Knob center travels
    // knob.width / 2 in from each end, so fractions 0 / 0.5 / 1 line up with
    // min / mid / max even on a 1...100 range. Drawn a little below the track.
    let span = maxValue - minValue
    guard span > 0 else { return }
    let travelMinX = rect.minX + knob.width / 2
    let travelWidth = rect.width - knob.width
    // Slight gap under the track so ticks sit below the bar, not flush on it.
    let gap: CGFloat = 2
    let attached = flipped ? track.maxY + gap : track.minY - gap
    let tickLen: CGFloat = 2.5
    let fractions: [CGFloat] = [0, 0.5, 1]
    NSColor.tertiaryLabelColor.setStroke()
    for fraction in fractions {
      let x = (travelMinX + fraction * travelWidth).rounded() + 0.5
      let tick = NSBezierPath()
      tick.move(to: NSPoint(x: x, y: attached))
      tick.line(to: NSPoint(x: x, y: flipped ? attached + tickLen : attached - tickLen))
      tick.lineWidth = 1.5
      tick.lineCapStyle = .round
      tick.stroke()
    }
  }
}

final class MenuHairline: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    translatesAutoresizingMaskIntoConstraints = false
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let color = dark ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.1)
    layer?.backgroundColor = color.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

final class ProBadge: NSView {
  private let label = NSTextField(labelWithString: "PRO")
  private var lastHeight: CGFloat = -1

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 9.5, weight: .bold)
    label.textColor = textOnAccent()
    label.translatesAutoresizingMaskIntoConstraints = false
    toolTip = "Unlock the ramp with Pro"
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      heightAnchor.constraint(equalToConstant: 15),
    ])
    setContentHuggingPriority(.required, for: .horizontal)
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
  }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.controlAccentColor.cgColor
      layer?.cornerRadius = bounds.height / 2
      label.textColor = textOnAccent()
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func layout() {
    super.layout()
    if bounds.height != lastHeight {
      lastHeight = bounds.height
      needsDisplay = true
    }
  }
}

// Appearance rows. The stock button tracks until mouseUp, and that loop does
// not send the action while a menu is tracking.
final class MenuActionButton: NSButton {
  private var hoverArea: NSTrackingArea?
  private var isHovered = false
  private var deliveredDown = false
  private var restingTitle: NSAttributedString?
  private var restingTint: NSColor?

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    deliveredDown = true
    sendAction(action, to: target)
  }

  override func mouseUp(with event: NSEvent) {
    if deliveredDown {
      deliveredDown = false
      return
    }
    guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    sendAction(action, to: target)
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
    guard isEnabled, !isHovered else { return }
    isHovered = true
    restingTitle = attributedTitle
    restingTint = contentTintColor
    let highlighted = NSMutableAttributedString(attributedString: attributedTitle)
    highlighted.addAttribute(
      .foregroundColor,
      value: NSColor.alternateSelectedControlTextColor,
      range: NSRange(location: 0, length: highlighted.length)
    )
    attributedTitle = highlighted
    contentTintColor = .alternateSelectedControlTextColor
    needsDisplay = true
  }

  override func mouseExited(with event: NSEvent) {
    clearHover()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      deliveredDown = false
      clearHover()
    }
  }

  func setStyle(title: String, image: NSImage?, color: NSColor) {
    self.image = image
    imagePosition = .imageLeading
    let resting = NSAttributedString(
      string: "  \(title)",
      attributes: [
        .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        .foregroundColor: color,
      ]
    )
    if isHovered {
      restingTitle = resting
      restingTint = color
      let highlighted = NSMutableAttributedString(attributedString: resting)
      highlighted.addAttribute(
        .foregroundColor,
        value: NSColor.alternateSelectedControlTextColor,
        range: NSRange(location: 0, length: highlighted.length)
      )
      attributedTitle = highlighted
      contentTintColor = .alternateSelectedControlTextColor
    } else {
      contentTintColor = color
      attributedTitle = resting
    }
    needsDisplay = true
  }

  private func clearHover() {
    guard isHovered else { return }
    isHovered = false
    if let restingTitle {
      attributedTitle = restingTitle
      self.restingTitle = nil
    }
    contentTintColor = restingTint
    restingTint = nil
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    if isHovered && isEnabled {
      NSColor.selectedContentBackgroundColor.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current?.cgContext.translateBy(x: 6, y: 0)
    super.draw(dirtyRect)
    NSGraphicsContext.restoreGraphicsState()
  }
}

// hitTest receives a point in the superview. A check against bounds misses any
// row that is not at the origin, and the menu then has nothing to click.
// mouseDown runs the action itself. A button's tracking loop waits for
// mouseUp inside menu tracking and never sends it.
@MainActor
class MenuHitControl: NSControl {
  private var deliveredDown = false

  override func hitTest(_ point: NSPoint) -> NSView? {
    isMousePoint(point, in: frame) ? self : nil
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override var acceptsFirstResponder: Bool { false }

  override var isOpaque: Bool { false }

  override func mouseDown(with event: NSEvent) {
    deliveredDown = true
    menuClick()
  }

  // A sticky menu click can arrive as mouseUp when mouseDown went to the menu.
  override func mouseUp(with event: NSEvent) {
    if deliveredDown {
      deliveredDown = false
      return
    }
    menuClick()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      deliveredDown = false
    }
  }

  func menuClick() {}
}
