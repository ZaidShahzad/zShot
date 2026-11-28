        for dx in [-step, 0, step] {
            for dy in [-step, 0, step] where dx != 0 || dy != 0 {import AppKit
import ZShotCore

/// Tool picker, color and thickness buttons, Copy, and Close, shown next to the Selection.
/// The color and thickness buttons each show the current choice and open `choices` with every option.
@MainActor
final class Toolbar: NSView {
    var onCommand: (@MainActor (Command) -> Void)?
    /// The row of colors or thicknesses above its button. The owner adds it to the Toolbar's superview, so it can sit outside
    /// the Toolbar, and routes clicks on it like clicks on the Toolbar.
    let choices = ChoiceStrip()

    /// The Toolbar buttons that open `choices`, in order.
    private enum Picker: Int, CaseIterable {
        case swatch, thickness
    }

    private var toolButtons: [NSButton] = []
    private var pickerButtons: [NSButton] = []
    /// Shown in `choices` while their Picker is open.
    private var swatchButtons: [NSButton] = []
    private var thicknessButtons: [NSButton] = []
    private var openPicker: Picker?
    private var shownStyle: ToolStyle?

    init() {
        super.init(frame: .zero)
        let background = GlassBackground.make()

        toolButtons = Tool.allCases.enumerated().map { index, tool in
            button(image: NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.rawValue), tag: index, action: #selector(toolPressed))
        }
        pickerButtons = Picker.allCases.map { picker in
            button(image: nil, tag: picker.rawValue, action: #selector(pickerPressed))
        }
        swatchButtons = Swatch.allCases.enumerated().map { index, swatch in
            button(image: Self.swatchImage(swatch), tag: index, action: #selector(swatchPressed))
        }
        thicknessButtons = Thickness.allCases.enumerated().map { index, thickness in
            button(image: Self.thicknessImage(thickness), tag: index, action: #selector(thicknessPressed))
        }
        let copy = button(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy"), tag: 0, action: #selector(copyPressed))
        let close = button(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close"), tag: 0, action: #selector(closePressed))

        let groups: [[NSView]] = [toolButtons, pickerButtons, [copy, close]]
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)
        for group in groups {
            for view in group {
                stack.addArrangedSubview(view)
            }
            if let last = group.last {
                stack.setCustomSpacing(18, after: last)
            }
        }
        setFrameSize(stack.fittingSize)
        GlassBackground.fit(background, in: self)
        stack.frame = bounds
        stack.autoresizingMask = [.width, .height]
        addSubview(stack)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func update(style: ToolStyle) {
        guard style != shownStyle else { return }
        shownStyle = style
        highlight(toolButtons, selected: Tool.allCases.firstIndex(of: style.tool))
        highlight(swatchButtons, selected: Swatch.allCases.firstIndex(of: style.swatch))
        highlight(thicknessButtons, selected: Thickness.allCases.firstIndex(of: style.thickness))
        pickerButtons[Picker.swatch.rawValue].image = Self.swatchImage(style.swatch)
        pickerButtons[Picker.thickness.rawValue].image = Self.thicknessImage(style.thickness)
    }

    /// Hides `choices`. Does nothing when they are already hidden.
    func closeChoices() {
        guard openPicker != nil else { return }
        openPicker = nil
        choices.isHidden = true
        highlight(pickerButtons, selected: nil)
    }

    private func highlight(_ buttons: [NSButton], selected: Int?) {
        for (index, button) in buttons.enumerated() {
            (button as? ToolbarButton)?.isChosen = index == selected
        }
    }

    private func button(image: NSImage?, tag: Int, action: Selector) -> NSButton {
        let side = ToolbarButton.side
        let button = ToolbarButton(frame: NSRect(x: 0, y: 0, width: side, height: side))
        button.image = image
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.tag = tag
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: side).isActive = true
        button.heightAnchor.constraint(equalToConstant: side).isActive = true
        return button
    }

    /// Centered above `button`, kept on the display; below the Toolbar when there is no room above.
    private func placeChoices(above button: NSButton) {
        guard let container = choices.superview else { return }
        let gap: CGFloat = 6
        let size = choices.frame.size
        let anchor = button.convert(button.bounds, to: container)
        let bar = convert(bounds, to: container)
        let area = container.bounds
        var y = bar.maxY + gap
        if y + size.height > area.maxY {
            y = bar.minY - gap - size.height
        }
        let x = min(max(anchor.midX - size.width / 2, area.minX + gap), area.maxX - size.width - gap)
        choices.setFrameOrigin(CGPoint(x: x, y: y))
    }

    @objc private func toolPressed(_ sender: NSButton) {
        closeChoices()
        onCommand?(.selectTool(Tool.allCases[sender.tag]))
    }

    /// Opens its Picker's choices, or closes them when they are already open.
    @objc private func pickerPressed(_ sender: NSButton) {
        guard let picker = Picker(rawValue: sender.tag) else { return }
        guard openPicker != picker else {
            closeChoices()
            return
        }
        openPicker = picker
        highlight(pickerButtons, selected: picker.rawValue)
        choices.show(picker == .swatch ? swatchButtons : thicknessButtons)
        placeChoices(above: sender)
    }

    @objc private func swatchPressed(_ sender: NSButton) {
        closeChoices()
        onCommand?(.selectSwatch(Swatch.allCases[sender.tag]))
    }

    @objc private func thicknessPressed(_ sender: NSButton) {
        closeChoices()
        onCommand?(.selectThickness(Thickness.allCases[sender.tag]))
    }

    @objc private func copyPressed(_ sender: NSButton) {
        onCommand?(.finish)
    }

    @objc private func closePressed(_ sender: NSButton) {
        onCommand?(.cancel)
    }

    private static func swatchImage(_ swatch: Swatch) -> NSImage {
        let color = swatch.cgColor
        return NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let circle = rect.insetBy(dx: 2, dy: 2)
            context.setFillColor(color)
            context.fillEllipse(in: circle)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: circle)
            return true
        }
    }

    private static func thicknessImage(_ thickness: Thickness) -> NSImage {
        let width = thickness.lineWidth * 1.25
        let image = NSImage(size: NSSize(width: 27, height: 27), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: rect.minX + 5, y: rect.midY))
            context.addLine(to: CGPoint(x: rect.maxX - 5, y: rect.midY))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// A row of colors or thicknesses that a Toolbar button opens. Hidden until then.
@MainActor
final class ChoiceStrip: NSView {
    private let stack = NSStackView()
    private let background = GlassBackground.make()

    init() {
        super.init(frame: .zero)
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)
        addSubview(stack)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows `buttons` in place of any shown before, sized to fit them.
    func show(_ buttons: [NSButton]) {
        for view in stack.arrangedSubviews {
            view.removeFromSuperview()
        }
        for button in buttons {
            stack.addArrangedSubview(button)
        }
        setFrameSize(stack.fittingSize)
        GlassBackground.fit(background, in: self)
        stack.frame = bounds
        isHidden = false
    }
}

/// The Toolbar's rounded background, shared by its choices: Liquid Glass on macOS 26, a blurred material before.
@MainActor
private enum GlassBackground {
    static func make() -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            return glass
        }
        let material = NSVisualEffectView()
        material.material = .hudWindow
        material.blendingMode = .withinWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.masksToBounds = true
        return material
    }

    /// Puts `background` behind everything in `view`, filling it with the Toolbar's rounded corners.
    static func fit(_ background: NSView, in view: NSView) {
        if background.superview !== view {
            view.addSubview(background, positioned: .below, relativeTo: nil)
        }
        background.frame = view.bounds
        background.autoresizingMask = [.width, .height]
        let radius: CGFloat = 12
        if #available(macOS 26, *), let glass = background as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else {
            background.layer?.cornerRadius = radius
        }
    }
}

/// A Toolbar button, one and a half times the usual size. The chosen one gets a green highlight centered in its own bounds.
private final class ToolbarButton: NSButton {
    static let side: CGFloat = 42

    var isChosen = false {
        didSet {
            guard isChosen != oldValue else { return }
            // A dark icon on the green reads clearly; white on green washed out.
            contentTintColor = isChosen ? NSColor.black.withAlphaComponent(0.85) : nil
            needsDisplay = true
        }
    }

    /// Clicks work on the first press even though zShot is never the active app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isChosen {
            let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 9, yRadius: 9)
            OverlayStyle.handle.setFill()
            pill.fill()
            drawWhiteOutline()
        }
        super.draw(dirtyRect)
    }

    /// A crisp half-point white outline under the dark icon: the icon in white, stamped one pixel out in eight directions.
    /// On a 1x display a pixel is a whole point, so the ring is drawn at half strength to read as half as thick.
    /// The button then draws the dark icon on top.
    private func drawWhiteOutline() {
        guard let base = image else { return }
        let icon = symbolConfiguration.flatMap { base.withSymbolConfiguration($0) } ?? base
        let size = icon.size
        let scale = window?.backingScaleFactor ?? 2
        let step = 1 / scale
        let ringColor = NSColor.white.withAlphaComponent(scale >= 2 ? 1 : 0.5)
        let white = NSImage(size: size, flipped: false) { rect in
            icon.draw(in: rect)
            ringColor.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        let origin = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        for dx in [-step, 0, step] {
            for dy in [-step, 0, step] where dx != 0 || dy != 0 {
                white.draw(in: CGRect(x: origin.x + dx, y: origin.y + dy, width: size.width, height: size.height))
            }
        }
    }
}

extension Tool {
    /// The SF Symbol for the Tool, shared by its Toolbar button and its pointer.
    var symbolName: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .pen: return "scribble"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        }
    }
}
