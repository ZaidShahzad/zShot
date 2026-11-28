import AppKit
import ZShotCore

/// Screenshot mode's window on one display. Built at launch and kept ordered out until the Capture hotkey.
/// It never activates zShot, so the frontmost app keeps focus.
@MainActor
final class OverlayPanel: NSPanel {
    let displayScreen: NSScreen
    let screenFrame: CGRect
    var onInput: (@MainActor (Input) -> Void)?

    private let backdrop: BackdropView
    private let liftedView = LiftedView(frame: .zero)
    private let chrome: ChromeView
    private let canvas = CanvasView(frame: .zero)
    private let handles: HandlesView
    /// The picked Annotation's dotted box and handles, the same as the Selection's.
    private let pickedHandles: HandlesView
    private let sizeLabel = NSTextField(labelWithString: "")
    private let toolStrip = Toolbar()
    private var mouseDownInToolbar = false
    /// The rect the handles were last laid out on, in global points, so the pointer can turn into a resize pointer over them.
    private var renderedHandles: CGRect?
    /// The Selection and Tool as last rendered, so the pointer over the Selection shows what a press will draw.
    private var renderedSelection: CGRect?
    private var renderedTool = Tool.arrow
    private var renderedSwatch = Swatch.red
    /// The handle being dragged, as last rendered.
    private var draggedHandle: SelectionHandle?
    /// The picked Annotation's box as last rendered, in global points, so the pointer turns into a hand or a resize pointer on it.
    private var renderedPick: CGRect?
    private var isMovingPicked = false
    private var isDrawing = false
    /// A text is being typed, so keys type into it instead of picking Tools.
    private var isTyping = false

    init(screen: NSScreen) {
        displayScreen = screen
        screenFrame = screen.frame
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        backdrop = BackdropView(frame: bounds)
        chrome = ChromeView(frame: bounds)
        handles = HandlesView(frame: bounds)
        pickedHandles = HandlesView(frame: bounds, outlined: true)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        // The shielding level sits above every other window, the Dock included, so nothing draws over Screenshot mode.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        setFrame(screen.frame, display: false)

        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeLabel.textColor = .white
        sizeLabel.alignment = .center
        sizeLabel.wantsLayer = true
        sizeLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        sizeLabel.layer?.cornerRadius = 6
        sizeLabel.layer?.borderWidth = 1
        sizeLabel.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        sizeLabel.isHidden = true

        chrome.autoresizingMask = [.width, .height]
        handles.autoresizingMask = [.width, .height]
        pickedHandles.autoresizingMask = [.width, .height]
        backdrop.addSubview(liftedView)
        backdrop.addSubview(chrome)
        backdrop.addSubview(canvas)
        backdrop.addSubview(handles)
        backdrop.addSubview(pickedHandles)
        backdrop.addSubview(sizeLabel)
        backdrop.addSubview(toolStrip)
        backdrop.addSubview(toolStrip.choices)
        contentView = backdrop
        initialFirstResponder = backdrop

        toolStrip.isHidden = true
        toolStrip.onCommand = { [weak self] command in
            self?.onInput?(.command(command))
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func setFrozenImage(_ image: CGImage?) {
        backdrop.image = image
    }

    /// Shows one window, captured by itself, over the frozen image and under the dim and the Annotations.
    /// Its frame may run past this display.
    func setLifted(_ lifted: LiftedWindow?) {
        guard let lifted else {
            liftedView.hide()
            return
        }
        let frame = lifted.image.frame
        liftedView.show(
            lifted.image.image,
            frame: frame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY),
            visible: lifted.visible.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) })
    }

    func show() {
        orderFrontRegardless()
        _ = makeFirstResponder(backdrop)
    }

    /// `selectedWindow` is the window the Selection came from, outlined like a hovered window. Areas and displays get a square.
    func render(_ session: ScreenshotSession, selectedWindow: WindowTarget?, showsToolbar: Bool) {
        let origin = screenFrame.origin
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }

        var hole: ChromeView.Hole?
        var selection: CGRect?
        var selectingSize: CGSize?
        switch session.phase {
        case .choosing(let hover), .pressing(_, let hover):
            if let hover {
                hole = .window(hover.offsetBy(dx: -origin.x, dy: -origin.y))
            } else if session.displayUnderMouse == screenFrame {
                // Over the desktop a click takes the whole display, so the whole display lights up.
                hole = .area(backdrop.bounds)
            }
        case .selecting(let anchor, let current):
            let rect = Geometry.rect(from: anchor, to: current)
            hole = .area(local(rect))
            selectingSize = rect.size
        case .annotating(let rect, _):
            if let selectedWindow {
                hole = .window(selectedWindow.offsetBy(dx: -origin.x, dy: -origin.y))
            } else {
                hole = .area(local(rect))
            }
            selection = rect
        }

        let handleRect = session.handleTarget.map { session.handleLayout(for: $0) }
        // TEMP diagnostics for the handle cut-off bug; remove once fixed.
        if handleRect != renderedHandles, let target = session.handleTarget, let handleRect {
            let area = session.handleArea.map { NSStringFromRect($0) }.joined(separator: " ")
            Log.app.notice("diag handles screen=\(NSStringFromRect(self.screenFrame), privacy: .public) target=\(NSStringFromRect(target), privacy: .public) layout=\(NSStringFromRect(handleRect), privacy: .public) area=\(area, privacy: .public)")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chrome.update(hole: hole, outline: handleRect.map(local))
        handles.update(rect: handleRect.map(local))
        let pickedFrame = session.pickedFrame
        pickedHandles.update(rect: pickedFrame.map(local))
        CATransaction.commit()
        renderedHandles = handleRect
        draggedHandle = session.activeHandle
        isMovingPicked = session.isMovingPicked
        isDrawing = session.isDrawing
        isTyping = session.typingAnnotation != nil
        // A new Selection, Tool, or picked box changes the pointer without the mouse moving.
        let pointerChanged = pickedFrame != renderedPick || (selection != nil
            && (renderedSelection == nil || session.style.tool != renderedTool || session.style.swatch != renderedSwatch))
        renderedPick = pickedFrame
        renderedSelection = selection
        renderedTool = session.style.tool
        renderedSwatch = session.style.swatch

        if let selection {
            let frame = local(selection).intersection(backdrop.bounds)
            canvas.isHidden = frame.isNull
            if !frame.isNull {
                canvas.show(
                    session.annotations, caret: session.typingAnnotation, frame: frame,
                    globalOrigin: CGPoint(x: frame.minX + origin.x, y: frame.minY + origin.y))
            }
        } else {
            canvas.isHidden = true
        }

        let readout: String?
        switch session.phase {
        case .choosing, .pressing:
            // Like macOS's own screenshot pointer: the position in points from the display's top-left corner.
            readout = "\(Int((session.mouse.x - origin.x).rounded(.down)))  \(Int((screenFrame.maxY - session.mouse.y).rounded(.down)))"
        case .selecting:
            let scale = displayScreen.backingScaleFactor
            readout = selectingSize.map { "\(Int(($0.width * scale).rounded())) \u{00D7} \(Int(($0.height * scale).rounded()))" }
        case .annotating:
            readout = nil
        }
        if let readout, screenFrame.contains(session.mouse) {
            sizeLabel.stringValue = readout
            sizeLabel.sizeToFit()
            sizeLabel.setFrameSize(NSSize(width: sizeLabel.frame.width + 12, height: sizeLabel.frame.height + 4))
            let mouse = CGPoint(x: session.mouse.x - origin.x, y: session.mouse.y - origin.y)
            var labelOrigin = CGPoint(x: mouse.x + 12, y: mouse.y - 12 - sizeLabel.frame.height)
            labelOrigin.x = min(labelOrigin.x, backdrop.bounds.maxX - sizeLabel.frame.width)
            labelOrigin.y = max(labelOrigin.y, 0)
            sizeLabel.setFrameOrigin(labelOrigin)
            sizeLabel.isHidden = false
        } else {
            sizeLabel.isHidden = true
        }

        if showsToolbar, let selection {
            toolStrip.update(style: session.style)
            toolStrip.setFrameOrigin(toolbarOrigin(for: local(selection)))
            toolStrip.isHidden = false
        } else {
            toolStrip.closeChoices()
            toolStrip.isHidden = true
        }

        if pointerChanged && screenFrame.contains(session.mouse) {
            updatePointer(at: session.mouse)
        }
    }

    /// Below the Selection, right aligned; above it if there is no room; inside its bottom edge otherwise.
    private func toolbarOrigin(for selection: CGRect) -> CGPoint {
        let gap: CGFloat = 8
        let size = toolStrip.frame.size
        let bounds = backdrop.bounds
        var y = selection.minY - gap - size.height
        if y < bounds.minY {
            y = selection.maxY + gap
            if y + size.height > bounds.maxY {
                y = selection.minY + gap
            }
        }
        let x = min(max(selection.maxX - size.width, bounds.minX + gap), bounds.maxX - size.width - gap)
        return CGPoint(x: x, y: y)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if !isKeyWindow { makeKey() }
            mouseDownInToolbar = isOverToolbar(event.locationInWindow)
            if mouseDownInToolbar {
                super.sendEvent(event)
            } else {
                // A press anywhere else, such as one starting a mark, closes the Toolbar's choices.
                toolStrip.closeChoices()
                // The second press of a double-click edits the text the first one picked, so it must not also grab it.
                let point = globalPoint(event)
                onInput?(event.clickCount == 2 ? .doubleClick(point) : .mouseDown(point))
                if isMovingPicked {
                    NSCursor.closedHand.set()
                }
            }
        case .leftMouseDragged:
            if mouseDownInToolbar {
                super.sendEvent(event)
            } else {
                if isMovingPicked {
                    NSCursor.closedHand.set()
                } else if let draggedHandle {
                    ResizeCursor.cursor(for: draggedHandle).set()
                } else if isDrawing {
                    ToolCursor.cursor(for: renderedTool, in: renderedSwatch).set()
                }
                onInput?(.mouseDragged(globalPoint(event)))
            }
        case .leftMouseUp:
            if mouseDownInToolbar {
                super.sendEvent(event)
            } else {
                let point = globalPoint(event)
                onInput?(.mouseUp(point))
                // A finished drag leaves the pointer as it was mid-drag, such as a closed hand, until the mouse moves.
                updatePointer(at: point)
            }
            mouseDownInToolbar = false
        case .mouseMoved:
            if !isKeyWindow { makeKey() }
            let point = globalPoint(event)
            updatePointer(at: point)
            onInput?(.mouseMoved(point))
        case .flagsChanged:
            onInput?(.shiftChanged(event.modifierFlags.contains(.shift)))
        case .keyDown:
            if !handleKey(event) {
                super.sendEvent(event)
            }
        default:
            super.sendEvent(event)
        }
    }

    /// Set on every move: zShot never activates, so cursor rects alone don't reliably hold. `point` is in global points.
    /// For views whose cursor updates should follow the same rules as mouse moves.
    func refreshPointer() {
        updatePointer(at: NSEvent.mouseLocation)
    }

    private func updatePointer(at point: CGPoint) {
        // While a mark is being drawn the pointer stays the tool, wherever it passes.
        if isDrawing {
            ToolCursor.cursor(for: renderedTool, in: renderedSwatch).set()
        } else if isMovingPicked {
            NSCursor.closedHand.set()
        } else if let draggedHandle {
            ResizeCursor.cursor(for: draggedHandle).set()
        } else if isOverToolbar(convertPoint(fromScreen: point)) {
            NSCursor.arrow.set()
        } else if let pick = renderedPick, let handle = SelectionHandle.hit(point, in: pick, radius: ScreenshotSession.handleRadius) {
            // The picked box takes a press before the Selection's handles, so its pointer does too.
            ResizeCursor.cursor(for: handle).set()
        } else if let pick = renderedPick, pick.contains(point) {
            NSCursor.openHand.set()
        } else if let rect = renderedHandles,
                  let handle = SelectionHandle.hit(
                      point, in: rect,
                      radius: renderedSelection == nil ? ScreenshotSession.handleRadius : ScreenshotSession.handleGrabReach) {
            ResizeCursor.cursor(for: handle).set()
        } else if let selection = renderedSelection, selection.contains(point) {
            ToolCursor.cursor(for: renderedTool, in: renderedSwatch).set()
        } else {
            ScreenshotCursor.shared.set()
        }
    }

    /// `point` is in window coordinates. The Toolbar's open choices count as the Toolbar.
    private func isOverToolbar(_ point: CGPoint) -> Bool {
        (!toolStrip.isHidden && toolStrip.frame.contains(point))
            || (!toolStrip.choices.isHidden && toolStrip.choices.frame.contains(point))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleKey(event)
    }

    /// Typed text comes straight from `characters`, without an input method, so dead keys and IME composition are not supported.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        let input: Input?
        if isTyping {
            input = Input.whileTyping(
                keyCode: event.keyCode,
                typed: event.characters,
                characters: event.charactersIgnoringModifiers,
                command: flags.contains(.command),
                shift: flags.contains(.shift))
        } else {
            input = Command.from(
                keyCode: event.keyCode,
                characters: event.charactersIgnoringModifiers,
                command: flags.contains(.command),
                shift: flags.contains(.shift)
            ).map { Input.command($0) }
        }
        guard let input else { return false }
        toolStrip.closeChoices()
        onInput?(input)
        return true
    }

    /// The content view is not flipped, so window coordinates convert straight to global AppKit points.
    private func globalPoint(_ event: NSEvent) -> CGPoint {
        guard let window = event.window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }
}

/// Holds the frozen display image as layer contents, so it is shown without redrawing.
private final class BackdropView: NSView {
    var image: CGImage? {
        didSet { needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var wantsUpdateLayer: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateLayer() {
        layer?.contents = image
    }

    override func cursorUpdate(with event: NSEvent) {
        if let panel = window as? OverlayPanel {
            panel.refreshPointer()
        } else {
            ScreenshotCursor.shared.set()
        }
    }
}

/// Holds a lifted window's image as layer contents, stretched to the view and masked to its visible part.
private final class LiftedView: NSView {
    private let imageLayer = CALayer()
    private let visibleMask = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        imageLayer.contentsGravity = .resize
        imageLayer.mask = visibleMask
        layer?.addSublayer(imageLayer)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `frame` is in the superview's coordinates and `visible` in this view's. Fades in when it was hidden.
    func show(_ image: CGImage, frame: CGRect, visible: [CGRect]) {
        self.frame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        visibleMask.frame = bounds
        imageLayer.contents = image
        let path = CGMutablePath()
        path.addRects(visible)
        visibleMask.path = path
        CATransaction.commit()

        guard isHidden else { return }
        isHidden = false
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.07
        layer?.add(fade, forKey: "opacity")
    }

    func hide() {
        isHidden = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()
    }
}

/// Dims everything outside the hole and borders it. The dim and the border share one hole path, so they move together.
/// A window hole also stays dimmed, and unbordered, where other windows cover it.
private final class ChromeView: NSView {
    enum Hole: Equatable {
        /// The hovered or selected window: rounded like a window, outlined in dotted in the accent color, cross-fades to the next window.
        case window(WindowTarget)
        /// An area being dragged out, or a dragged or full-display Selection: square, outlined in dotted in the accent color, follows the mouse exactly.
        case area(CGRect)
    }

    private static let windowCornerRadius: CGFloat = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) ? 16 : 10

    private let dim = CAShapeLayer()
    /// While dragging, the hole moves on every mouse event. Moving four solid layers costs nothing,
    /// unlike re-rasterizing a full-screen shape, so areas are dimmed with these instead of `dim`.
    private let areaDims: [CALayer] = (0..<4).map { _ in CALayer() }
    /// Dims the covered parts of a window hole. They are rects, so `coveredMask` trims them to the rounded outline;
    /// adding them to `dim`'s even-odd path instead would brighten the window's rounded corners.
    private let coveredDim = CAShapeLayer()
    private let coveredMask = CAShapeLayer()
    private let border = CAShapeLayer()
    /// Keeps a window's border to its visible parts.
    private let borderMask = CAShapeLayer()
    /// A soft drop shadow around the highlighted window, like a raised window. `shadowMask` keeps it on what lies behind the window.
    private let windowShadow = CAShapeLayer()
    private let shadowMask = CAShapeLayer()
    private var hole: Hole?
    private var outlineRect: CGRect?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let dimColor = NSColor.black.withAlphaComponent(0.75).cgColor
        dim.fillColor = dimColor
        dim.fillRule = .evenOdd
        dim.path = CGPath(rect: bounds, transform: nil)
        coveredDim.fillColor = dimColor
        OverlayStyle.styleOutline(border)
        windowShadow.fillColor = NSColor.black.cgColor
        windowShadow.shadowColor = NSColor.black.cgColor
        windowShadow.shadowOpacity = 0.55
        windowShadow.shadowRadius = 14
        windowShadow.shadowOffset = CGSize(width: 0, height: -6)
        windowShadow.isHidden = true
        windowShadow.mask = shadowMask
        layOutShapes()
        layer?.addSublayer(dim)
        for areaDim in areaDims {
            areaDim.backgroundColor = dimColor
            areaDim.isHidden = true
            layer?.addSublayer(areaDim)
        }
        layer?.addSublayer(windowShadow)
        layer?.addSublayer(coveredDim)
        layer?.addSublayer(border)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layOutShapes()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 1
        for shape in shapes {
            shape.contentsScale = scale
        }
    }

    /// Every path and mask is in the view's coordinates, so each shape layer fills the view.
    private var shapes: [CAShapeLayer] { [dim, coveredDim, coveredMask, border, borderMask, windowShadow, shadowMask] }

    private func layOutShapes() {
        for shape in shapes {
            shape.frame = bounds
        }
    }

    /// `outline` is the rect the handles sit on, in this view's coordinates. The dotted line follows it, so where an edge hides
    /// behind the Dock or menu bar or runs off the display, the line closes just inside and the handles sit on it.
    func update(hole newHole: Hole?, outline newOutline: CGRect?) {
        guard newHole != hole || newOutline != outlineRect else { return }
        let previous = hole
        hole = newHole
        outlineRect = newOutline

        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        // Borders sit inside the hole. Outside it, a hole touching a display edge would draw a line on the next display.
        var borderPath: CGPath?
        var coveredPath: CGPath?
        var shadowPath: CGPath?
        var area: CGRect?
        switch newHole {
        case .window(let target):
            let width = OverlayStyle.outlineWidth
            let rect = target.frame
            let outline = Self.roundedRect(rect, radius: Self.windowCornerRadius)
            dimPath.addPath(outline)
            shadowPath = outline
            // Only the display the window is on draws its outline, so its edge never shows on a neighboring display.
            if !rect.intersection(bounds).isEmpty {
                let line = newOutline ?? rect
                borderPath = Self.roundedRect(line.insetBy(dx: width / 2, dy: width / 2), radius: Self.windowCornerRadius - width / 2)
            }
            if !target.covered.isEmpty {
                let covered = CGMutablePath()
                covered.addRects(target.covered)
                coveredPath = covered
                coveredMask.path = outline
                let visible = CGMutablePath()
                visible.addRects(target.visible)
                borderMask.path = visible
            }
        case .area(let rect):
            area = rect
            borderPath = OverlayStyle.outlinePath(newOutline ?? rect)
        case nil:
            break
        }

        if let area {
            layOutAreaDims(around: area)
        } else {
            dim.path = dimPath
        }
        dim.isHidden = area != nil
        for areaDim in areaDims {
            areaDim.isHidden = area == nil
        }
        // Masks only while part of the window is covered, so the usual unobstructed window costs no masking pass.
        coveredDim.path = coveredPath
        coveredDim.mask = coveredPath == nil ? nil : coveredMask
        border.mask = coveredPath == nil ? nil : borderMask
        border.path = borderPath
        windowShadow.isHidden = shadowPath == nil
        windowShadow.path = shadowPath
        windowShadow.shadowPath = shadowPath
        if case .window(let target) = newHole {
            // A shadow only falls on what is behind the window: never on the window itself,
            // on windows in front of it, or on the Dock and menu bar.
            let reach = WindowRegions.shadowReach
            let outside = CGMutablePath()
            outside.addRects(WindowRegions.subtract(
                [target.frame] + target.inFront, from: bounds.insetBy(dx: -reach, dy: -reach)))
            shadowMask.path = outside
        }

        switch (previous, newHole) {
        case (.some(.window(_)), .some(.window(_))):
            // Only the dimming fades. The old outline and shadow vanish at once, so nothing lingers on the last window.
            border.removeAllAnimations()
            windowShadow.removeAllAnimations()
            Self.crossFade(dim)
            Self.crossFade(coveredDim)
        case (_, .some(.window(_))):
            dim.removeAllAnimations()
            coveredDim.removeAllAnimations()
            border.removeAllAnimations()
            windowShadow.removeAllAnimations()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.04
            border.add(fade, forKey: "opacity")
            windowShadow.add(fade, forKey: "opacity")
        default:
            dim.removeAllAnimations()
            coveredDim.removeAllAnimations()
            border.removeAllAnimations()
            windowShadow.removeAllAnimations()
        }
    }

    private func layOutAreaDims(around rect: CGRect) {
        let b = bounds
        let h = rect.intersection(b)
        guard !h.isNull else {
            areaDims[0].frame = b
            for areaDim in areaDims.dropFirst() { areaDim.frame = .zero }
            return
        }
        areaDims[0].frame = CGRect(x: b.minX, y: h.maxY, width: b.width, height: b.maxY - h.maxY)
        areaDims[1].frame = CGRect(x: b.minX, y: b.minY, width: b.width, height: h.minY - b.minY)
        areaDims[2].frame = CGRect(x: b.minX, y: h.minY, width: h.minX - b.minX, height: h.height)
        areaDims[3].frame = CGRect(x: h.maxX, y: h.minY, width: b.maxX - h.maxX, height: h.height)
    }

    /// Fades from what is on screen now to the new window, so a fast sweep stays smooth. Purely visual: input never waits.
    private static func crossFade(_ layer: CALayer) {
        let transition = CATransition()
        transition.type = .fade
        transition.duration = 0.05
        transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(transition, forKey: kCATransition)
    }

    /// CGPath traps on a corner radius over half the shorter side.
    private static func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let clamped = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
    }
}

/// Draws Annotations, sized to the part of the Selection on this display so it clips them for free.
private final class CanvasView: NSView {
    private var annotations: [Annotation] = []
    /// The text being typed, which gets a caret.
    private var caret: Annotation?
    private var globalOrigin: CGPoint = .zero

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ annotations: [Annotation], caret: Annotation?, frame: CGRect, globalOrigin: CGPoint) {
        isHidden = false
        if self.frame != frame {
            self.frame = frame
            needsDisplay = true
        }
        if self.annotations != annotations || self.caret != caret || self.globalOrigin != globalOrigin {
            self.annotations = annotations
            self.caret = caret
            self.globalOrigin = globalOrigin
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: -globalOrigin.x, y: -globalOrigin.y)
        AnnotationRenderer.draw(annotations, in: context)
        if let caret {
            AnnotationRenderer.drawCaret(after: caret, in: context)
        }
    }
}

/// The eight resize handles of the Selection, or of the hovered window or display before there is one, or of the picked
/// Annotation. Each display draws the part of each handle that falls on it.
private final class HandlesView: NSView {
    /// Corner handles are circles; edge handles are pills lying along their edge. Green with a thin dark edge.
    private static let cornerSize = CGSize(width: 9, height: 9)
    private static let edgeLength: CGFloat = 18
    private static let edgeThickness: CGFloat = 7
    private let dots: [CALayer] = SelectionHandle.allCases.map { _ in CALayer() }
    /// The dotted line along the rect, for the picked Annotation's box. The Selection's line is ChromeView's, which masks it.
    private let dottedLine: CAShapeLayer?

    init(frame: NSRect, outlined: Bool = false) {
        dottedLine = outlined ? CAShapeLayer() : nil
        super.init(frame: frame)
        wantsLayer = true
        if let dottedLine {
            OverlayStyle.styleOutline(dottedLine)
            layer?.addSublayer(dottedLine)
        }
        for (handle, dot) in zip(SelectionHandle.allCases, dots) {
            let size = Self.size(of: handle)
            dot.bounds = CGRect(origin: .zero, size: size)
            dot.cornerRadius = min(size.width, size.height) / 2
            dot.backgroundColor = OverlayStyle.handle.cgColor
            dot.borderWidth = 1
            dot.borderColor = NSColor.black.withAlphaComponent(0.3).cgColor
            dot.shadowColor = NSColor.black.cgColor
            dot.shadowOpacity = 0.3
            dot.shadowRadius = 1.5
            dot.shadowOffset = CGSize(width: 0, height: -0.5)
            dot.shadowPath = CGPath(roundedRect: dot.bounds, cornerWidth: dot.cornerRadius, cornerHeight: dot.cornerRadius, transform: nil)
            dot.isHidden = true
            layer?.addSublayer(dot)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        dottedLine?.contentsScale = window?.backingScaleFactor ?? 1
    }

    private static func size(of handle: SelectionHandle) -> CGSize {
        switch handle {
        case .top, .bottom: return CGSize(width: edgeLength, height: edgeThickness)
        case .left, .right: return CGSize(width: edgeThickness, height: edgeLength)
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return cornerSize
        }
    }

    /// `rect` is the session's handle layout in this view's coordinates; nil hides every handle.
    /// Handles sit centered on the outline, straddling it. Call inside a transaction with actions disabled.
    func update(rect: CGRect?) {
        if let dottedLine {
            dottedLine.frame = bounds
            dottedLine.path = rect.map(OverlayStyle.outlinePath)
        }
        for (handle, dot) in zip(SelectionHandle.allCases, dots) {
            guard let rect, handle.isAvailable(on: rect, radius: ScreenshotSession.handleRadius) else {
                dot.isHidden = true
                continue
            }
            dot.position = handle.point(in: rect)
            dot.isHidden = !dot.frame.intersects(bounds)
        }
    }
}

/// The pointer over a resize handle: macOS's own frame resize pointers on macOS 15 and later, the plain resize pointers before.
@MainActor
enum ResizeCursor {
    static func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15, *) {
            switch handle {
            case .topLeft: return .frameResize(position: .topLeft, directions: .all)
            case .top: return .frameResize(position: .top, directions: .all)
            case .topRight: return .frameResize(position: .topRight, directions: .all)
            case .left: return .frameResize(position: .left, directions: .all)
            case .right: return .frameResize(position: .right, directions: .all)
            case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
            case .bottom: return .frameResize(position: .bottom, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            }
        }
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .crosshair
        }
    }
}

/// Screenshot mode's pointer: macOS's own screenshot crosshair, shape and size 1:1, recolored so the lines are solid accent color
/// with a thin dark edge. The original ships inside HIServices; if a future macOS moves it, zShot uses the standard crosshair.
@MainActor
enum ScreenshotCursor {
    static let shared: NSCursor = load() ?? .crosshair
    /// The color of every pointer's lines, in sRGB so its components can be written straight into pixels.
    static let lineColor: NSColor = OverlayStyle.accent

    private static func load() -> NSCursor? {
        let folder = URL(fileURLWithPath: "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors/screenshotselection")
        guard let original = NSImage(contentsOf: folder.appendingPathComponent("cursor.pdf")),
              let painted = painted(original, scale: 2)
        else { return nil }
        let info = NSDictionary(contentsOf: folder.appendingPathComponent("info.plist"))
        let hotX = (info?["hotx"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? original.size.width / 2
        let hotY = (info?["hoty"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? original.size.height / 2
        return NSCursor(image: painted, hotSpot: NSPoint(x: hotX, y: hotY))
    }

    /// Paints the asset's lines solid in `lineColor`, keeping its exact shape, and adds a soft dark edge so it reads on light screens.
    private static func painted(_ image: NSImage, scale: CGFloat) -> NSImage? {
        let width = Int((image.size.width * scale).rounded())
        let height = Int((image.size.height * scale).rounded())
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4)
        else { return nil }
        // Drawing through AppKit renders the PDF as vectors at full resolution.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        let red = lineColor.redComponent
        let green = lineColor.greenComponent
        let blue = lineColor.blueComponent
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            // The lines are dark gray at about 85% opacity. Make them solid, in the line color (premultiplied by alpha).
            let alpha = CGFloat(min(255, Int(pixels[offset + 3]) * 3 / 2))
            pixels[offset] = UInt8((alpha * red).rounded())
            pixels[offset + 1] = UInt8((alpha * green).rounded())
            pixels[offset + 2] = UInt8((alpha * blue).rounded())
            pixels[offset + 3] = UInt8(alpha)
        }
        guard let lines = context.makeImage(), let result = edged(lines, scale: scale) else { return nil }
        return NSImage(cgImage: result, size: image.size)
    }

    /// `lines` with a soft dark edge around them, so they read on light screens. `scale` is pixels per point.
    static func edged(_ lines: CGImage, scale: CGFloat) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: lines.width, height: lines.height, bitsPerComponent: 8, bytesPerRow: lines.width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setShadow(offset: .zero, blur: 1.5 * scale, color: NSColor.black.withAlphaComponent(0.9).cgColor)
        context.draw(lines, in: CGRect(x: 0, y: 0, width: lines.width, height: lines.height))
        return context.makeImage()
    }
}

/// The pointer over the Selection: the standard arrow, tip as the hot spot, with the selected Tool's symbol small, in the
/// current color, level with the tip on its right. Built once per Tool and color, on first use.
@MainActor
enum ToolCursor {
    private static var cursors: [String: NSCursor] = [:]

    static func cursor(for tool: Tool, in swatch: Swatch) -> NSCursor {
        let key = "\(tool.rawValue).\(swatch.rawValue)"
        if let cursor = cursors[key] { return cursor }
        let cursor = make(tool, swatch)
        cursors[key] = cursor
        return cursor
    }

    private static func make(_ tool: Tool, _ swatch: Swatch) -> NSCursor {
        let arrow = NSCursor.arrow
        let arrowSize = arrow.image.size
        let badge: CGFloat = 12
        // The arrow image has padding around the visible arrow, so the badge is placed from the tip, not the image's edge:
        // just right of the tip and level with it, close without touching the arrow.
        let tip = arrow.hotSpot
        // Room above the arrow image when the badge reaches past its top, so the tip stays the hot spot.
        let headroom = max(0, badge / 2 + 1 - tip.y)
        let size = CGSize(width: max(arrowSize.width, tip.x + 15 + badge / 2 + 1), height: arrowSize.height + headroom)
        let badgeCenter = CGPoint(x: tip.x + 15, y: arrowSize.height - tip.y)
        let color = NSColor(cgColor: swatch.cgColor) ?? .systemRed
        let image = NSImage(size: size, flipped: false) { _ in
            arrow.image.draw(in: CGRect(x: 0, y: 0, width: arrowSize.width, height: arrowSize.height))
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            if let symbol = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                // A thin dark edge keeps light colors like white or yellow readable on any background.
                let edge = NSShadow()
                edge.shadowColor = NSColor.black.withAlphaComponent(0.8)
                edge.shadowBlurRadius = 1.5
                edge.shadowOffset = .zero
                edge.set()
                let symbolSize = symbol.size
                symbol.draw(in: CGRect(
                    x: badgeCenter.x - symbolSize.width / 2, y: badgeCenter.y - symbolSize.height / 2,
                    width: symbolSize.width, height: symbolSize.height))
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: tip.x, y: tip.y + headroom))
    }
}

/// One color for Screenshot mode's outlines and pointers, so they always match.
enum OverlayStyle {
    static let accent = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// The resize handles and the chosen Toolbar button.
    static let handle = NSColor.systemGreen
    static let outlineWidth: CGFloat = 1

    /// The dotted line around the Selection and the picked Annotation: short square dashes with gaps as wide.
    static func styleOutline(_ line: CAShapeLayer) {
        line.fillColor = nil
        line.strokeColor = accent.cgColor
        line.lineWidth = outlineWidth
        line.lineDashPattern = [3, 3]
        line.lineCap = .butt
    }

    /// A square dotted line just inside `rect`.
    static func outlinePath(_ rect: CGRect) -> CGPath {
        CGPath(rect: rect.insetBy(dx: outlineWidth / 2, dy: outlineWidth / 2), transform: nil)
    }
}
