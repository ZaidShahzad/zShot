import CoreGraphics

public enum Phase: Equatable, Sendable {
    /// Crosshair; `hover` is the window under the mouse.
    case choosing(hover: WindowTarget?)
    /// Mouse is down but has not moved past the drag threshold yet.
    case pressing(origin: CGPoint, hover: WindowTarget?)
    case selecting(anchor: CGPoint, current: CGPoint)
    case annotating(selection: CGRect, draft: Draft?)
}

public enum Command: Equatable, Sendable {
    case cancel, undo, redo, finish, fullDisplay
    /// The Esc key: unpicks the picked Annotation, or with nothing picked, cancels.
    case escape
    /// Removes the picked Annotation.
    case delete
    case selectTool(Tool)
    case selectSwatch(Swatch)
    case selectThickness(Thickness)
}

public enum Input: Equatable, Sendable {
    case mouseMoved(CGPoint)
    case mouseDown(CGPoint)
    case mouseDragged(CGPoint)
    case mouseUp(CGPoint)
    /// The second press of a double-click, sent in place of its `mouseDown`. On a placed text it types into that text again.
    case doubleClick(CGPoint)
    case shiftChanged(Bool)
    case command(Command)
    /// Appends to the text being typed. A new line is "\n".
    case typed(String)
    case deleteBackward
    case commitText
    /// Drops the text being typed, staying in Screenshot mode.
    case discardText
}

public enum Outcome: Equatable, Sendable {
    case cancel
    case finish(selection: CGRect, annotations: [Annotation])
}

/// Screenshot mode state. All points and rects are global AppKit points.
public struct ScreenshotSession: Sendable {
    public static let dragThreshold: CGFloat = 4
    /// How close to a resize handle's center a press grabs it.
    public static let handleRadius: CGFloat = 8
    /// How far a handle's center must sit from the usable area's edge for the whole handle to show.
    /// Once there is a Selection, a press only grabs a handle this close to its center; anything farther starts a mark.
    public static let handleGrabReach: CGFloat = 6
    public static let handleClearance: CGFloat = 6
    /// The same, next to the Dock or menu bar.
    public static let barClearance: CGFloat = 14
    /// How far a picked Annotation's box sits outside its bounds.
    public static let pickPadding: CGFloat = 4

    public let displays: [CGRect]
    /// Front to back.
    public private(set) var windows: [WindowTarget] = []
    public private(set) var phase: Phase = .choosing(hover: nil)
    /// The window a click chose, while it is still the Selection.
    public private(set) var selectedWindow: WindowTarget?
    public var style: ToolStyle
    public private(set) var history = AnnotationHistory()
    public private(set) var mouse: CGPoint
    public private(set) var shiftDown = false
    /// Where handles may sit: each display's usable part, without the menu bar or Dock. Empty means anywhere.
    public var handleArea: [CGRect] = []
    /// Set only while annotating with no draft: a press either grabs a handle or starts an Annotation.
    private var resize: Resize?
    /// Set only while annotating with no draft: the text being typed with the text Tool, or a placed text being edited.
    /// A press anywhere commits it.
    private var typing: TextDraft?
    /// The placed Annotation whose box and handles show, as an index into `history.annotations`. A press inside its box moves it
    /// and its handles scale it. Only Annotations with `Shape.bounds` can be picked: so far, text.
    public private(set) var pickedAnnotation: Int?
    /// Set only while the picked Annotation is being moved or scaled.
    private var transform: Transform?

    /// A drag on the picked Annotation. It always works from the Annotation as it was at the press, so the drag is one step.
    private struct Transform: Sendable {
        let start: Annotation
        let startBounds: CGRect
        let press: CGPoint
        /// Nil moves. A handle scales, keeping the opposite handle where it was.
        let handle: SelectionHandle?
        var current: Annotation

        init(start: Annotation, startBounds: CGRect, press: CGPoint, handle: SelectionHandle?) {
            self.start = start
            self.startBounds = startBounds
            self.press = press
            self.handle = handle
            current = start
        }

        func annotation(at point: CGPoint) -> Annotation {
            let delta = CGVector(dx: point.x - press.x, dy: point.y - press.y)
            var result = start
            guard let handle else {
                result.shape = start.shape.moved(by: delta)
                return result
            }
            // The handle follows the pointer. The scale is how far along the line from the opposite handle it has gone,
            // so corners scale smoothly in any direction and edges scale by their own axis.
            let anchor = handle.opposite.point(in: startBounds)
            let grabbed = handle.point(in: startBounds)
            let reach = CGVector(dx: grabbed.x - anchor.x, dy: grabbed.y - anchor.y)
            let lengthSquared = reach.dx * reach.dx + reach.dy * reach.dy
            guard lengthSquared > 0 else { return start }
            let along = (reach.dx + delta.dx) * reach.dx + (reach.dy + delta.dy) * reach.dy
            result.shape = start.shape.scaled(by: along / lengthSquared, keeping: handle.opposite)
            return result
        }
    }

    /// Takes the current color and thickness until it is committed, so changing either restyles it live.
    /// An edited text keeps its own until the user picks another.
    private struct TextDraft: Sendable {
        /// The text's top-left corner.
        let origin: CGPoint
        var text = ""
        /// The placed text being edited, as an index into `history.annotations`. Nil for a new text.
        var editing: Int? = nil
        /// An edited text's own color. Nil takes the current style's.
        var swatch: Swatch? = nil
        /// An edited text's own Thickness and font size. Nil takes the current style's.
        var sizing: (thickness: Thickness, size: CGFloat)? = nil
    }

    /// A handle drag. It always resizes the Selection as it was at the press, so dragging past the opposite edge flips cleanly.
    private struct Resize: Sendable {
        let handle: SelectionHandle
        let start: CGRect
        /// From the press to the handle's center, so the edge does not jump to the pointer.
        let offset: CGPoint

        func selection(to point: CGPoint) -> CGRect {
            handle.resized(start, to: CGPoint(x: point.x + offset.x, y: point.y + offset.y))
        }
    }

    /// The handle being dragged, while the Selection or the picked Annotation is being resized.
    public var activeHandle: SelectionHandle? { resize?.handle ?? transform?.handle }

    /// The picked Annotation is being dragged to a new place.
    public var isMovingPicked: Bool {
        guard let transform else { return false }
        return transform.handle == nil
    }

    /// The picked Annotation's box as it should appear right now, its handles on its edges. Nil when nothing is picked.
    public var pickedFrame: CGRect? {
        guard let pickedAnnotation else { return nil }
        return Self.box(of: transform?.current ?? history.annotations[pickedAnnotation])
    }

    /// The rect whose handles show and can be grabbed: the Selection, or before there is one,
    /// the hovered window or the display under the pointer.
    /// A mark is being drawn right now.
    public var isDrawing: Bool {
        if case .annotating(_, .some) = phase { return true }
        return false
    }

    public var handleTarget: CGRect? {
        switch phase {
        case .choosing(let hover), .pressing(_, let hover):
            return hover?.frame ?? displayUnderMouse
        case .selecting(let anchor, let current):
            return Geometry.rect(from: anchor, to: current)
        case .annotating(let selection, _):
            return selection
        }
    }

    /// The rect `rect`'s handles are laid out on. Kept inside the part of `handleArea` it touches, and pulled in from any edge
    /// at, near, or past that area's edge, so no handle hides under the menu bar or Dock or runs off the display.
    public func handleLayout(for rect: CGRect) -> CGRect {
        // The usable area of the one display holding most of the rect. A bounding box over several displays
        // would reach past one display's Dock or edges and leave handles cut off there.
        func overlap(_ area: CGRect) -> CGFloat {
            let shared = area.intersection(rect)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        guard let area = handleArea.max(by: { overlap($0) < overlap($1) }), overlap(area) > 0 else { return rect }
        // Handles straddle the outline. Only where that would put part of one off the usable area is the edge pulled in,
        // just far enough for the handle to show whole.
        // Against the Dock or menu bar, where the usable area stops short of the display's edge, handles keep a wider gap
        // so they read as sitting above the Dock rather than tucked against it.
        let display = displays.first { $0.contains(CGPoint(x: area.midX, y: area.midY)) } ?? area
        func clearance(_ insetByBar: Bool) -> CGFloat { insetByBar ? Self.barClearance : Self.handleClearance }
        let left = clearance(area.minX > display.minX)
        let right = clearance(area.maxX < display.maxX)
        let bottom = clearance(area.minY > display.minY)
        let top = clearance(area.maxY < display.maxY)
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if minX < area.minX + left { minX = area.minX + left }
        if maxX > area.maxX - right { maxX = area.maxX - right }
        if minY < area.minY + bottom { minY = area.minY + bottom }
        if maxY > area.maxY - top { maxY = area.maxY - top }
        // A sliver along an edge collapses to its middle rather than turning inside out.
        if minX > maxX {
            minX = (minX + maxX) / 2
            maxX = minX
        }
        if minY > maxY {
            minY = (minY + maxY) / 2
            maxY = minY
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public init(displays: [CGRect], windows: [WindowTarget], style: ToolStyle, mouse: CGPoint) {
        self.displays = displays
        self.style = style
        self.mouse = mouse
        setWindows(windows)
    }

    /// The text being typed or edited, as it should appear right now. Nil when no text is being typed; keys then type into it.
    public var typingAnnotation: Annotation? {
        guard let typing else { return nil }
        let thickness = typing.sizing?.thickness ?? style.thickness
        return Annotation(
            shape: .text(typing.text, at: typing.origin, size: typing.sizing?.size ?? thickness.fontSize),
            swatch: typing.swatch ?? style.swatch, thickness: thickness)
    }

    /// History, with the picked Annotation where it is being dragged and the text being edited in place of its original,
    /// plus the Annotation being drawn or typed, as it should appear right now.
    public var annotations: [Annotation] {
        var shown = history.annotations
        if let transform, let pickedAnnotation {
            shown[pickedAnnotation] = transform.current
        }
        if let typingAnnotation {
            if let editing = typing?.editing {
                shown[editing] = typingAnnotation
            } else {
                shown.append(typingAnnotation)
            }
        } else if case .annotating(_, let draft?) = phase {
            shown.append(draft.annotation(constrained: shiftDown))
        }
        return shown
    }

    /// The display a click selects when no window is under the pointer.
    public var displayUnderMouse: CGRect? { display(at: mouse) }

    public mutating func setWindows(_ windows: [WindowTarget]) {
        self.windows = windows
        if case .choosing = phase {
            phase = .choosing(hover: window(at: mouse))
        }
    }

    public mutating func handle(_ input: Input) -> Outcome? {
        switch input {
        case .mouseMoved(let point):
            let target = handleTarget
            mouse = point
            // A handle reaches past its window's edge, so the hover holds while the pointer is on one.
            if case .choosing = phase, grabbedHandle(at: point, on: target) == nil {
                phase = .choosing(hover: window(at: point))
            }
        case .mouseDown(let point):
            mouse = point
            mouseDown(at: point)
        case .mouseDragged(let point):
            mouse = point
            mouseDragged(to: point)
        case .mouseUp(let point):
            mouse = point
            mouseUp(at: point)
        case .doubleClick(let point):
            mouse = point
            if !editText(at: point) {
                mouseDown(at: point)
            }
        case .shiftChanged(let down):
            shiftDown = down
        case .command(let command):
            return handle(command)
        case .typed(let characters):
            typing?.text += characters
        case .deleteBackward:
            if typing?.text.isEmpty == false {
                _ = typing?.text.removeLast()
            }
        case .commitText:
            commitTyping()
        case .discardText:
            // An edited text goes back to how it was, picked as it was before the double-click.
            if let editing = typing?.editing {
                pickedAnnotation = editing
            }
            typing = nil
        }
        return nil
    }

    private mutating func mouseDown(at point: CGPoint) {
        switch phase {
        case .choosing(let hover):
            // A press on a handle selects its rect, as a click would, and starts resizing it in the same press.
            if let target = handleTarget, let handle = grabbedHandle(at: point, on: target) {
                selectedWindow = hover
                phase = .annotating(selection: target, draft: nil)
                startResize(handle, on: target, at: point)
            } else {
                phase = .pressing(origin: point, hover: window(at: point))
            }
        case .annotating(let selection, _):
            commitTransform()
            commitTyping()
            // The picked Annotation's box comes first, so the Selection's handles never take a press meant for it.
            if let grab = grabPicked(at: point) {
                transform = grab
            } else if let handle = grabbedHandle(at: point, on: selection, reach: Self.handleGrabReach) {
                pickedAnnotation = nil
                startResize(handle, on: selection, at: point)
            } else if let index = pickableAnnotation(at: point), let bounds = history.annotations[index].shape.bounds {
                // A press on another placed Annotation picks it, whatever the Tool, and dragging on moves it.
                // Its handles were not showing, so even a press near a corner moves it.
                pickedAnnotation = index
                transform = Transform(start: history.annotations[index], startBounds: bounds, press: point, handle: nil)
            } else {
                pickedAnnotation = nil
                if style.tool == .text {
                    if selection.contains(point) {
                        typing = TextDraft(origin: point)
                    }
                } else {
                    phase = .annotating(selection: selection, draft: Draft(style: style, start: point))
                }
            }
        case .pressing, .selecting:
            break
        }
    }

    private mutating func mouseDragged(to point: CGPoint) {
        switch phase {
        case .pressing(let origin, _):
            if abs(point.x - origin.x) >= Self.dragThreshold || abs(point.y - origin.y) >= Self.dragThreshold {
                phase = .selecting(anchor: origin, current: point)
            }
        case .selecting(let anchor, _):
            phase = .selecting(anchor: anchor, current: point)
        case .annotating(let selection, var draft?):
            draft.extend(to: point)
            phase = .annotating(selection: selection, draft: draft)
        case .annotating(let selection, .none):
            if var transform {
                transform.current = transform.annotation(at: point)
                self.transform = transform
            } else if let resize {
                let resized = resize.selection(to: point)
                // A resized window is a plain area: it no longer matches the window, so it is no longer outlined or lifted as one.
                if resized != selection {
                    selectedWindow = nil
                    phase = .annotating(selection: resized, draft: nil)
                }
            }
        case .choosing:
            break
        }
    }

    private mutating func mouseUp(at point: CGPoint) {
        switch phase {
        case .pressing(_, let hover):
            selectedWindow = hover
            if let selection = hover?.frame ?? display(at: point) {
                phase = .annotating(selection: selection, draft: nil)
            } else {
                phase = .choosing(hover: nil)
            }
        case .selecting(let anchor, _):
            selectedWindow = nil
            let selection = Geometry.rect(from: anchor, to: point)
            if selection.width >= 1 && selection.height >= 1 {
                phase = .annotating(selection: selection, draft: nil)
            } else {
                phase = .choosing(hover: window(at: point))
            }
        case .annotating(let selection, var draft?):
            draft.extend(to: point)
            commit(draft)
            phase = .annotating(selection: selection, draft: nil)
        case .annotating(_, .none):
            resize = nil
            commitTransform()
        case .choosing:
            break
        }
    }

    private mutating func handle(_ command: Command) -> Outcome? {
        switch command {
        case .cancel:
            return .cancel
        case .escape:
            guard pickedAnnotation != nil else { return .cancel }
            pickedAnnotation = nil
            transform = nil
        case .undo:
            // An edit is committed first, so undo takes back exactly the edit and redo can bring it back.
            if typing?.editing != nil {
                commitTyping()
            }
            // Undo first drops a new text being typed. With nothing typed yet it undoes the last Annotation as usual.
            let typedSomething = typingAnnotation.map { !$0.shape.isDegenerate } ?? false
            typing = nil
            transform = nil
            let count = history.annotations.count
            if !typedSomething && !history.undo() { return .cancel }
            unpickIfCountChanged(from: count)
        case .redo:
            // A redone step could shift what the edited text's index points at.
            if typing?.editing != nil {
                commitTyping()
            }
            transform = nil
            let count = history.annotations.count
            history.redo()
            unpickIfCountChanged(from: count)
        case .delete:
            guard let picked = pickedAnnotation else { return nil }
            transform = nil
            pickedAnnotation = nil
            history.remove(at: picked)
        case .finish:
            guard case .annotating(let selection, let draft) = phase else { return nil }
            if let draft { commit(draft) }
            commitTransform()
            commitTyping()
            phase = .annotating(selection: selection, draft: nil)
            return .finish(selection: selection, annotations: history.annotations)
        case .fullDisplay:
            if let display = displayUnderMouse {
                commitTyping()
                selectedWindow = nil
                resize = nil
                phase = .annotating(selection: display, draft: nil)
            }
        case .selectTool(let tool):
            commitTyping()
            style.tool = tool
        case .selectSwatch(let swatch):
            style.swatch = swatch
            typing?.swatch = nil
        case .selectThickness(let thickness):
            style.thickness = thickness
            typing?.sizing = nil
        }
        return nil
    }

    private func grabbedHandle(at point: CGPoint, on rect: CGRect?, reach: CGFloat = ScreenshotSession.handleRadius) -> SelectionHandle? {
        guard let rect else { return nil }
        return SelectionHandle.hit(point, in: handleLayout(for: rect), radius: reach)
    }

    /// The offset runs to the handle as drawn, which may sit inside an edge that is off screen or under the Dock.
    private mutating func startResize(_ handle: SelectionHandle, on selection: CGRect, at point: CGPoint) {
        let center = handle.point(in: handleLayout(for: selection))
        resize = Resize(handle: handle, start: selection, offset: CGPoint(x: center.x - point.x, y: center.y - point.y))
    }

    private mutating func commit(_ draft: Draft) {
        let annotation = draft.annotation(constrained: shiftDown)
        if !annotation.shape.isDegenerate {
            history.add(annotation)
        }
    }

    /// Adds the text being typed as one Annotation, unless it is blank, and picks it. An edited text is replaced in place as
    /// one step and picked, or removed as one step if left blank; an unchanged one adds no step. Stops typing.
    private mutating func commitTyping() {
        guard let typed = typingAnnotation else { return }
        let editing = typing?.editing
        typing = nil
        if let editing {
            if typed.shape.isDegenerate {
                history.remove(at: editing)
                pickedAnnotation = nil
            } else {
                if typed != history.annotations[editing] {
                    history.replace(at: editing, with: typed)
                }
                pickedAnnotation = editing
            }
        } else if !typed.shape.isDegenerate {
            history.add(typed)
            pickedAnnotation = history.annotations.count - 1
        }
    }

    /// A double-click on a placed text types into it again with its words, place, size, and color, the caret at the end.
    /// False when there is no text under `point`, so the press counts as a plain one.
    private mutating func editText(at point: CGPoint) -> Bool {
        guard case .annotating(_, .none) = phase else { return false }
        commitTransform()
        commitTyping()
        // The picked box, handles included, takes the press before the texts under it, as in `mouseDown`.
        let index = grabPicked(at: point) == nil ? pickableAnnotation(at: point) : pickedAnnotation
        guard let index else { return false }
        let original = history.annotations[index]
        guard case .text(let string, let origin, let size) = original.shape else { return false }
        pickedAnnotation = nil
        typing = TextDraft(
            origin: origin, text: string, editing: index, swatch: original.swatch,
            sizing: (thickness: original.thickness, size: size))
        return true
    }

    /// Records the drag on the picked Annotation as one step, unless it went nowhere.
    private mutating func commitTransform() {
        if let transform, let pickedAnnotation, transform.current != transform.start {
            history.replace(at: pickedAnnotation, with: transform.current)
        }
        transform = nil
    }

    /// A press on the picked Annotation: on one of its handles it scales, anywhere else in its box it moves.
    private func grabPicked(at point: CGPoint) -> Transform? {
        guard let pickedAnnotation else { return nil }
        let annotation = history.annotations[pickedAnnotation]
        guard let bounds = annotation.shape.bounds, let box = Self.box(of: annotation) else { return nil }
        let handle = SelectionHandle.hit(point, in: box, radius: Self.handleRadius)
        guard handle != nil || box.contains(point) else { return nil }
        return Transform(start: annotation, startBounds: bounds, press: point, handle: handle)
    }

    /// The frontmost placed Annotation whose box holds `point`.
    private func pickableAnnotation(at point: CGPoint) -> Int? {
        history.annotations.indices.reversed().first { Self.box(of: history.annotations[$0])?.contains(point) == true }
    }

    /// Undo and redo keep the pick only through a move or resize. Any step that adds or removes shifts what the index points at.
    private mutating func unpickIfCountChanged(from count: Int) {
        if history.annotations.count != count {
            pickedAnnotation = nil
        }
    }

    /// The box a picked Annotation shows: its bounds, padded.
    private static func box(of annotation: Annotation) -> CGRect? {
        annotation.shape.bounds?.insetBy(dx: -pickPadding, dy: -pickPadding)
    }

    private func display(at point: CGPoint) -> CGRect? {
        displays.first { $0.contains(point) }
    }

    /// Only the visible part counts, so a point over the Dock or a window in front never hovers the window behind it.
    private func window(at point: CGPoint) -> WindowTarget? {
        windows.first { window in window.visible.contains { $0.contains(point) } }
    }
}
