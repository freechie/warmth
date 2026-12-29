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
import Carbon

enum SettingsPage: String, CaseIterable {
  case settings
  case about

  var title: String {
    switch self {
    case .settings: "Settings"
    case .about: "About"
    }
  }

  var symbol: String {
    switch self {
    case .settings: "slider.horizontal.3"
    case .about: "info.circle"
    }
  }

  var itemIdentifier: NSToolbarItem.Identifier {
    NSToolbarItem.Identifier(rawValue)
  }
}

final class SettingsFlippedView: NSView {
  override var isFlipped: Bool { true }
}

final class SettingsFormCaption: NSTextField {
  override func layout() {
    super.layout()
    let width = bounds.width
    if width > 1, abs(preferredMaxLayoutWidth - width) > 0.5 {
      preferredMaxLayoutWidth = width
      invalidateIntrinsicContentSize()
    }
  }
}

final class SettingsDot: NSView {
  var color: NSColor = .secondaryLabelColor {
    didSet { needsDisplay = true }
  }

  override var isFlipped: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
  }
}

final class SettingsRowSeparator: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let color = dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.06)
    layer?.backgroundColor = color.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

final class SettingsGroupView: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let scale = window?.backingScaleFactor ?? 2
    layer?.cornerCurve = .continuous
    layer?.cornerRadius = 12
    layer?.borderWidth = 1 / max(scale, 1)
    let fill = dark ? NSColor(white: 1, alpha: 0.045) : NSColor(white: 0, alpha: 0.025)
    let border = dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.06)
    layer?.backgroundColor = fill.cgColor
    layer?.borderColor = border.cgColor
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

private final class TintSwatch: NSControl {
  var tint: BarTint = .accent
  var chosen = false {
    didSet {
      setAccessibilityValue(chosen ? 1 : 0)
      needsDisplay = true
    }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    setAccessibilityValue(0)
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setAccessibilityElement(true)
    setAccessibilityRole(.radioButton)
    setAccessibilityValue(0)
  }

  override var acceptsFirstResponder: Bool { true }

  override var focusRingMaskBounds: NSRect { bounds }

  override func drawFocusRingMask() {
    NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
  }

  override func accessibilityPerformPress() -> Bool {
    sendAction(action, to: target)
    return true
  }

  override func keyDown(with event: NSEvent) {
    if event.charactersIgnoringModifiers == " "
      || event.keyCode == UInt16(kVK_Return)
      || event.keyCode == UInt16(kVK_ANSI_KeypadEnter)
    {
      sendAction(action, to: target)
    } else {
      super.keyDown(with: event)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: chosen ? 4 : 2, dy: chosen ? 4 : 2))
    barFillColor(tint).setFill()
    circle.fill()
    if chosen {
      let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
      ring.lineWidth = 2
      NSColor.labelColor.setStroke()
      ring.stroke()
    }
  }

  override func mouseDown(with event: NSEvent) {
    sendAction(action, to: target)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

final class TintChooser: NSStackView {
  var onPick: ((BarTint) -> Void)?
  private let accentLabel = NSTextField(labelWithString: "macOS Accent")
  private let well = NSColorWell()
  private var swatches: [TintSwatch] = []
  private var syncing = false
  private var customChosen = false
  private var custom = BarTint.custom(red: 0, green: 122, blue: 255)

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    orientation = .horizontal
    alignment = .bottom
    distribution = .fill
    spacing = 4
    setContentHuggingPriority(.defaultLow, for: .horizontal)
    accentLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    accentLabel.textColor = .secondaryLabelColor
    accentLabel.setAccessibilityLabel("macOS accent color")
    accentLabel.setContentHuggingPriority(.required, for: .horizontal)
    let accent = NSStackView(views: [accentLabel, swatch(for: .accent)])
    accent.orientation = .horizontal
    accent.alignment = .centerY
    accent.spacing = 4
    accent.setContentHuggingPriority(.required, for: .horizontal)
    let lead = NSView()
    lead.translatesAutoresizingMaskIntoConstraints = false
    lead.setContentHuggingPriority(.init(1), for: .horizontal)
    lead.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addArrangedSubview(lead)
    addArrangedSubview(accent)
    let rule = hairline()
    addArrangedSubview(rule)
    setCustomSpacing(8, after: accent)
    setCustomSpacing(8, after: rule)
    var lastPrimary: NSView?
    for primary in BarPrimary.allCases {
      let item = swatch(for: .primary(primary))
      addArrangedSubview(item)
      lastPrimary = item
    }
    let customRule = hairline()
    addArrangedSubview(customRule)
    if let lastPrimary {
      setCustomSpacing(8, after: lastPrimary)
    }
    setCustomSpacing(8, after: customRule)
    well.colorWellStyle = .minimal
    well.color = barFillColor(custom)
    well.target = self
    well.action = #selector(wellPicked(_:))
    well.setAccessibilityLabel("Custom color")
    well.translatesAutoresizingMaskIntoConstraints = false
    well.widthAnchor.constraint(equalToConstant: 28).isActive = true
    well.heightAnchor.constraint(equalToConstant: 28).isActive = true
    well.setContentHuggingPriority(.required, for: .horizontal)
    well.setContentCompressionResistancePriority(.required, for: .horizontal)
    let customLabel = NSTextField(labelWithString: "Custom")
    customLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    customLabel.textColor = .secondaryLabelColor
    customLabel.alignment = .center
    customLabel.lineBreakMode = .byClipping
    customLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    let customColumn = NSStackView(views: [customLabel, well])
    customColumn.orientation = .vertical
    customColumn.alignment = .centerX
    customColumn.spacing = 2
    customColumn.setContentHuggingPriority(.required, for: .horizontal)
    addArrangedSubview(customColumn)
    let trail = NSView()
    trail.translatesAutoresizingMaskIntoConstraints = false
    trail.setContentHuggingPriority(.init(1), for: .horizontal)
    trail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    addArrangedSubview(trail)
    lead.widthAnchor.constraint(equalTo: trail.widthAnchor).isActive = true
    show(.accent)
  }

  private func hairline() -> NSView {
    let rule = MenuHairline(frame: .zero)
    rule.translatesAutoresizingMaskIntoConstraints = false
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(rule)
    NSLayoutConstraint.activate([
      rule.widthAnchor.constraint(equalToConstant: 1),
      rule.heightAnchor.constraint(equalToConstant: 18),
      box.widthAnchor.constraint(equalToConstant: 1),
      box.heightAnchor.constraint(equalToConstant: 28),
      rule.centerXAnchor.constraint(equalTo: box.centerXAnchor),
      rule.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    box.setContentHuggingPriority(.required, for: .horizontal)
    box.setContentCompressionResistancePriority(.required, for: .horizontal)
    return box
  }

  private func swatch(for tint: BarTint) -> TintSwatch {
    let swatch = TintSwatch(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    swatch.tint = tint
    swatch.target = self
    swatch.action = #selector(swatchPicked(_:))
    swatch.setAccessibilityLabel(barTintTitle(tint))
    swatch.translatesAutoresizingMaskIntoConstraints = false
    swatch.widthAnchor.constraint(equalToConstant: 28).isActive = true
    swatch.heightAnchor.constraint(equalToConstant: 28).isActive = true
    swatches.append(swatch)
    return swatch
  }

  required init?(coder: NSCoder) {
    return nil
  }

  var isWellActive: Bool { well.isActive }

  func show(_ tint: BarTint) {
    syncing = true
    if case .custom = tint {
      custom = tint
      if !well.isActive {
        well.color = barFillColor(tint)
      }
    }
    for swatch in swatches {
      swatch.chosen = swatch.tint == tint
    }
    if case .custom = tint {
      customChosen = true
    } else {
      customChosen = false
    }
    updateWellBorder()
    syncing = false
  }

  private func updateWellBorder() {
    well.wantsLayer = true
    well.layer?.cornerRadius = 14
    well.layer?.borderWidth = customChosen ? 2 : 0
    effectiveAppearance.performAsCurrentDrawingAppearance {
      well.layer?.borderColor = NSColor.labelColor.cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateWellBorder()
  }

  @objc private func swatchPicked(_ sender: TintSwatch) {
    well.deactivate()
    show(sender.tint)
    onPick?(sender.tint)
  }

  @objc private func wellPicked(_ sender: NSColorWell) {
    if syncing { return }
    guard let color = sender.color.usingColorSpace(.sRGB) else { return }
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let tint = BarTint.custom(
      red: min(255, max(0, Int((red * 255).rounded()))),
      green: min(255, max(0, Int((green * 255).rounded()))),
      blue: min(255, max(0, Int((blue * 255).rounded())))
    )
    if customChosen && custom == tint { return }
    syncing = true
    custom = tint
    customChosen = true
    for swatch in swatches {
      swatch.chosen = false
    }
    updateWellBorder()
    syncing = false
    onPick?(tint)
  }
}

extension SettingsController {
  func aboutLink(_ title: String, _ url: String) -> NSButton {
    let button = NSButton(title: title, target: self, action: #selector(openLink(_:)))
    buttonLinks[ObjectIdentifier(button)] = url
    button.isBordered = false
    button.attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .foregroundColor: NSColor.linkColor,
        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
      ]
    )
    button.alignment = .left
    button.setAccessibilityLabel(title)
    return button
  }

  func aboutFinePrint(_ text: String) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    label.textColor = .secondaryLabelColor
    label.alignment = .center
    label.preferredMaxLayoutWidth = 420
    return label
  }

  func scroll(sections: [NSView]) -> NSView {
    let stack = NSStackView(views: sections)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 20
    stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 24, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let document = SettingsFlippedView()
    document.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      stack.topAnchor.constraint(equalTo: document.topAnchor),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
      stack.widthAnchor.constraint(equalTo: document.widthAnchor),
    ])
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.automaticallyAdjustsContentInsets = true
    scroll.documentView = document
    let clip = scroll.contentView
    NSLayoutConstraint.activate([
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
      document.topAnchor.constraint(equalTo: clip.topAnchor),
    ])
    return scroll
  }

  func section(_ title: String?, accessory: NSView? = nil, rows: [NSView], footer: String? = nil, width: CGFloat = SettingsController.cardWidth) -> NSView {
    var parts: [NSView] = []
    var header: NSView?
    if let title {
      let label = NSTextField(labelWithString: title)
      label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
      label.textColor = .labelColor
      label.lineBreakMode = .byTruncatingTail
      var headParts: [NSView] = [label]
      if let accessory {
        headParts.append(accessory)
      }
      let head = NSStackView(views: headParts)
      head.orientation = .horizontal
      head.alignment = .centerY
      head.spacing = 6
      head.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
      parts.append(head)
      header = head
    }
    parts.append(group(rows, width: width))
    if let footer {
      let foot = NSTextField(wrappingLabelWithString: footer)
      foot.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
      foot.textColor = .secondaryLabelColor
      foot.preferredMaxLayoutWidth = width - 20
      let footBox = NSStackView(views: [foot])
      footBox.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
      parts.append(footBox)
    }
    let stack = NSStackView(views: parts)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    if let header {
      stack.setCustomSpacing(8, after: header)
    }
    return stack
  }

  func group(_ rows: [NSView], width: CGFloat = SettingsController.cardWidth) -> NSView {
    var parts: [NSView] = []
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    for row in rows {
      if !parts.isEmpty {
        let line = SettingsRowSeparator(frame: .zero)
        line.wantsLayer = true
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: width - 28).isActive = true
        line.heightAnchor.constraint(equalToConstant: 1 / max(scale, 1)).isActive = true
        parts.append(line)
      }
      parts.append(row)
    }
    let stack = NSStackView(views: parts)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 0
    stack.translatesAutoresizingMaskIntoConstraints = false
    let box = SettingsGroupView()
    box.wantsLayer = true
    box.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      stack.topAnchor.constraint(equalTo: box.topAnchor),
      stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      box.widthAnchor.constraint(equalToConstant: width),
    ])
    return box
  }

  func row(_ title: String, caption: String?, control: NSView?, below: Bool = false, verticalPadding: CGFloat = 10, width: CGFloat = 480) -> NSView {
    let captionField = SettingsFormCaption(wrappingLabelWithString: caption ?? "")
    captionField.isHidden = caption == nil
    return row(title, captionView: captionField, control: control, below: below, verticalPadding: verticalPadding, width: width)
  }

  func row(_ title: String, captionView: NSTextField, control: NSView?, below: Bool = false, verticalPadding: CGFloat = 10, width: CGFloat = 480) -> NSView {
    let name = NSTextField(labelWithString: title)
    name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    name.textColor = .labelColor
    name.lineBreakMode = .byTruncatingTail
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    captionView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    captionView.textColor = .secondaryLabelColor
    captionView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    var texts: [NSView] = [name]
    if !captionView.isHidden || captionView.stringValue.isEmpty == false || captionView === maxCaption || captionView === fullCaption {
      texts.append(captionView)
    }
    let words = NSStackView(views: texts)
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)
    if texts.contains(captionView) {
      captionView.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true
    }
    let controlWidth = below || control == nil ? 0 : (control?.fittingSize.width ?? 0) + 16
    captionView.preferredMaxLayoutWidth = width - 28 - controlWidth
    if below {
      words.widthAnchor.constraint(equalToConstant: width - 28).isActive = true
    }
    var parts: [NSView] = [words]
    if let control {
      hug(control)
      if control.accessibilityLabel() == nil || control.accessibilityLabel()?.isEmpty == true {
        control.setAccessibilityLabel(title)
      }
      parts.append(control)
    }
    let line = NSStackView(views: parts)
    line.orientation = below ? .vertical : .horizontal
    line.alignment = below ? .leading : .centerY
    line.spacing = below ? 8 : 16
    if !below {
      line.distribution = .fill
      line.setHuggingPriority(.defaultLow, for: .horizontal)
    }
    if below, let control {
      control.widthAnchor.constraint(equalTo: words.widthAnchor).isActive = true
    }
    line.edgeInsets = NSEdgeInsets(top: verticalPadding, left: 14, bottom: verticalPadding, right: 14)
    line.translatesAutoresizingMaskIntoConstraints = false
    let row = NSView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
      line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      line.topAnchor.constraint(equalTo: row.topAnchor),
      line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      row.widthAnchor.constraint(equalToConstant: width),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    return row
  }

  func hug(_ view: NSView) {
    if view is TintChooser { return }
    if let stack = view as? NSStackView {
      let across = stack.orientation == .vertical
      let priority: NSLayoutConstraint.Priority = across ? .init(NSLayoutConstraint.Priority.defaultHigh.rawValue - 1) : .required
      stack.setHuggingPriority(priority, for: .horizontal)
      for part in stack.arrangedSubviews {
        hug(part)
      }
    } else {
      view.setContentHuggingPriority(.required, for: .horizontal)
      view.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
  }

  func settingsTile(size: CGFloat) -> NSImage {
    warmthAppTileImage(size: size)
  }

  func push(_ title: String, _ action: Selector, _ label: String) -> NSButton {
    let button = NSButton(title: title, target: self, action: action)
    button.bezelStyle = .rounded
    button.setAccessibilityLabel(label)
    return button
  }
}

func warmthAppTileImage(size: CGFloat) -> NSImage {
  let colors = [
    NSColor(srgbRed: 0.16, green: 0.17, blue: 0.42, alpha: 1),
    NSColor(srgbRed: 0.49, green: 0.25, blue: 0.53, alpha: 1),
    NSColor(srgbRed: 1.00, green: 0.62, blue: 0.34, alpha: 1),
  ]
  return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
    let tileRect = rect.insetBy(dx: rect.width * 0.1, dy: rect.width * 0.1)
    let tile = NSBezierPath(roundedRect: tileRect, xRadius: tileRect.width * 0.225, yRadius: tileRect.width * 0.225)
    NSGradient(colors: colors)?.draw(in: tile, angle: -90)
    let config = NSImage.SymbolConfiguration(pointSize: tileRect.width * 0.36, weight: .semibold)
      .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "sun.horizon", accessibilityDescription: "Warmth")?.withSymbolConfiguration(config) {
      let target = NSRect(
        x: tileRect.midX - symbol.size.width / 2,
        y: tileRect.midY - symbol.size.height / 2,
        width: symbol.size.width,
        height: symbol.size.height
      )
      symbol.draw(in: target)
    }
    return true
  }
}
