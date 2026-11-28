import CoreGraphics
import Testing
import ZShotCore

private let mainDisplay = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let sideDisplay = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
private let frontWindow = CGRect(x: 100, y: 100, width: 300, height: 200)
private let backWindow = CGRect(x: 50, y: 50, width: 800, height: 600)

/// Normal app windows, front to back.
private func targets(_ frames: [CGRect], displays: [CGRect] = [mainDisplay, sideDisplay]) -> [WindowTarget] {
    let windows = frames.enumerated().map { ScreenWindow(id: UInt32($0.offset + 1), frame: $0.element, isTarget: true) }
    return WindowRegions.targets(windows, displays: displays)
}

private func makeSession(mouse: CGPoint = CGPoint(x: 10, y: 10)) -> ScreenshotSession {
    ScreenshotSession(displays: [mainDisplay, sideDisplay], windows: targets([frontWindow, backWindow]), style: ToolStyle(), mouse: mouse)
}

private func hovered(_ session: ScreenshotSession) -> CGRect? {
    switch session.phase {
    case .choosing(let hover), .pressing(_, let hover):
        return hover?.frame
    case .selecting, .annotating:
        return nil
    }
}

private func selected(_ session: ScreenshotSession) -> CGRect? {
    if case .annotating(let selection, _) = session.phase { return selection }
    return nil
}

private func drag(_ session: inout ScreenshotSession, from start: CGPoint, to end: CGPoint) {
    _ = session.handle(.mouseDown(start))
    _ = session.handle(.mouseDragged(end))
    _ = session.handle(.mouseUp(end))
}

private func annotatingSession() -> ScreenshotSession {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 1000, y: 800), to: CGPoint(x: 1400, y: 850))
    return session
}

@Test func dragSelectsTheNormalizedArea() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 500, y: 400), to: CGPoint(x: 200, y: 100))
    #expect(selected(session) == CGRect(x: 200, y: 100, width: 300, height: 300))
}

@Test func dragAcrossDisplaysSpansBoth() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 1400, y: 100), to: CGPoint(x: 1500, y: 200))
    #expect(selected(session) == CGRect(x: 1400, y: 100, width: 100, height: 100))
}

@Test func hoverHighlightsFrontmostWindowUnderMouse() {
    var session = makeSession()
    _ = session.handle(.mouseMoved(CGPoint(x: 150, y: 150)))
    #expect(hovered(session) == frontWindow)
    _ = session.handle(.mouseMoved(CGPoint(x: 600, y: 500)))
    #expect(hovered(session) == backWindow)
    _ = session.handle(.mouseMoved(CGPoint(x: 1000, y: 800)))
    #expect(session.phase == .choosing(hover: nil))
}

@Test func hoverHighlightsOnlyTheVisiblePartOfACoveredWindow() {
    var session = makeSession()
    _ = session.handle(.mouseMoved(CGPoint(x: 600, y: 500)))
    guard case .choosing(let hover?) = session.phase else {
        Issue.record("Expected a hovered window")
        return
    }
    #expect(hover.frame == backWindow)
    #expect(hover.visible.allSatisfy { $0.intersection(frontWindow).isEmpty })
    #expect(!hover.covered.isEmpty && hover.covered.allSatisfy { frontWindow.contains($0) })
}

@Test func clickSelectsHoveredWindow() {
    var session = makeSession()
    let point = CGPoint(x: 150, y: 150)
    _ = session.handle(.mouseMoved(point))
    drag(&session, from: point, to: point)
    #expect(selected(session) == frontWindow)
}

@Test func clickSelectsAPartlyCoveredWindowWhole() {
    var session = makeSession()
    let point = CGPoint(x: 600, y: 500)
    drag(&session, from: point, to: point)
    #expect(selected(session) == backWindow)
}

@Test func clickRemembersTheChosenWindowWithItsCoveredPart() {
    var session = makeSession()
    let point = CGPoint(x: 600, y: 500)
    drag(&session, from: point, to: point)
    #expect(session.selectedWindow?.frame == backWindow)
    #expect(session.selectedWindow?.id == 2)
    #expect(session.selectedWindow?.covered.isEmpty == false)
    drag(&session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 200))
    #expect(session.selectedWindow?.frame == backWindow)
}

@Test func fullDisplayForgetsTheChosenWindow() {
    var session = makeSession()
    let point = CGPoint(x: 600, y: 500)
    drag(&session, from: point, to: point)
    _ = session.handle(.command(.fullDisplay))
    #expect(selected(session) == mainDisplay)
    #expect(session.selectedWindow == nil)
}

@Test func draggedAreaHasNoChosenWindow() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 150, y: 150), to: CGPoint(x: 160, y: 160))
    #expect(session.selectedWindow == nil)
}

@Test func dockCoversTheWindowBehindItAndHoversNothing() {
    let dock = CGRect(x: 0, y: 0, width: 1440, height: 70)
    let windows = WindowRegions.targets(
        [ScreenWindow(id: 1, frame: dock, isTarget: false), ScreenWindow(id: 2, frame: backWindow, isTarget: true)], displays: [mainDisplay])
    var session = ScreenshotSession(displays: [mainDisplay], windows: windows, style: ToolStyle(), mouse: CGPoint(x: 300, y: 60))
    #expect(session.phase == .choosing(hover: nil))
    _ = session.handle(.mouseMoved(CGPoint(x: 300, y: 80)))
    #expect(hovered(session) == backWindow)
}

@Test func invisibleFullScreenOverlayKeepsWindowsHoverable() {
    let windows = WindowRegions.targets(
        [ScreenWindow(id: 1, frame: mainDisplay, isTarget: false), ScreenWindow(id: 2, frame: frontWindow, isTarget: true)], displays: [mainDisplay])
    let session = ScreenshotSession(displays: [mainDisplay], windows: windows, style: ToolStyle(), mouse: CGPoint(x: 150, y: 150))
    #expect(hovered(session) == frontWindow)
}

@Test func dragUnderThresholdCountsAsClick() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 150, y: 150), to: CGPoint(x: 153, y: 147))
    #expect(selected(session) == frontWindow)
}

@Test func dragAtThresholdSelectsArea() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 150, y: 150), to: CGPoint(x: 160, y: 160))
    #expect(selected(session) == CGRect(x: 150, y: 150, width: 10, height: 10))
}

@Test func clickOnTheDesktopSelectsThatDisplay() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 1000, y: 800), to: CGPoint(x: 1000, y: 800))
    #expect(selected(session) == mainDisplay)
    #expect(session.selectedWindow == nil)

    var side = makeSession()
    drag(&side, from: CGPoint(x: 2000, y: 500), to: CGPoint(x: 2002, y: 501))
    #expect(selected(side) == sideDisplay)
}

@Test func desktopHoverPointsAtTheDisplayUnderTheMouse() {
    var session = makeSession()
    _ = session.handle(.mouseMoved(CGPoint(x: 2000, y: 500)))
    #expect(session.phase == .choosing(hover: nil))
    #expect(session.displayUnderMouse == sideDisplay)
}

@Test func windowsArrivingLaterAreClippedAndHovered() {
    var session = ScreenshotSession(displays: [mainDisplay], windows: [], style: ToolStyle(), mouse: CGPoint(x: 20, y: 20))
    session.setWindows(targets([CGRect(x: -100, y: -100, width: 200, height: 200)], displays: [mainDisplay]))
    #expect(hovered(session) == CGRect(x: 0, y: 0, width: 100, height: 100))
}

@Test func fullDisplaySelectsDisplayUnderMouse() {
    var session = makeSession(mouse: CGPoint(x: 2000, y: 500))
    _ = session.handle(.command(.fullDisplay))
    #expect(selected(session) == sideDisplay)
}

@Test func drawUndoRedo() {
    var session = annotatingSession()
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 840))
    let arrow = Annotation(
        shape: .arrow(from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 840)), swatch: .red, thickness: .medium)
    #expect(session.history.annotations == [arrow])

    let undo = session.handle(.command(.undo))
    #expect(undo == nil)
    #expect(session.history.annotations.isEmpty)
    let redo = session.handle(.command(.redo))
    #expect(redo == nil)
    #expect(session.history.annotations == [arrow])
}

@Test func undoWithNothingLeftCancels() {
    var session = annotatingSession()
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 840))
    let firstUndo = session.handle(.command(.undo))
    #expect(firstUndo == nil)
    let secondUndo = session.handle(.command(.undo))
    #expect(secondUndo == .cancel)
}

@Test func undoWhileChoosingCancels() {
    var session = makeSession()
    let undo = session.handle(.command(.undo))
    #expect(undo == .cancel)
}

@Test func escCancelsFromAnyPhase() {
    var choosing = makeSession()
    let fromChoosing = choosing.handle(.command(.cancel))
    #expect(fromChoosing == .cancel)
    var annotating = annotatingSession()
    let fromAnnotating = annotating.handle(.command(.cancel))
    #expect(fromAnnotating == .cancel)
}

@Test func degenerateAnnotationsAreDropped() {
    var session = annotatingSession()
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1100, y: 810))
    _ = session.handle(.command(.selectTool(.rectangle)))
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 810))
    _ = session.handle(.command(.selectTool(.pen)))
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1100, y: 810))
    #expect(session.history.annotations.isEmpty)
}

@Test func penKeepsEveryPoint() {
    var session = annotatingSession()
    _ = session.handle(.command(.selectTool(.pen)))
    _ = session.handle(.mouseDown(CGPoint(x: 1100, y: 810)))
    _ = session.handle(.mouseDragged(CGPoint(x: 1110, y: 820)))
    _ = session.handle(.mouseDragged(CGPoint(x: 1120, y: 815)))
    _ = session.handle(.mouseUp(CGPoint(x: 1130, y: 830)))
    let points = [CGPoint(x: 1100, y: 810), CGPoint(x: 1110, y: 820), CGPoint(x: 1120, y: 815), CGPoint(x: 1130, y: 830)]
    #expect(session.history.annotations.map(\.shape) == [.pen(points)])
}

@Test func styleChangesApplyToNextAnnotation() {
    var session = annotatingSession()
    _ = session.handle(.command(.selectTool(.circle)))
    _ = session.handle(.command(.selectSwatch(.blue)))
    _ = session.handle(.command(.selectThickness(.thick)))
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1150, y: 830))
    let circle = Shape.make(tool: .circle, start: CGPoint(x: 1100, y: 810), end: CGPoint(x: 1150, y: 830), constrained: false)
    let expected = Annotation(shape: circle, swatch: .blue, thickness: .thick)
    #expect(session.history.annotations == [expected])
}

@Test func shiftConstrainsTheDraftLive() {
    var session = annotatingSession()
    _ = session.handle(.command(.selectTool(.rectangle)))
    _ = session.handle(.mouseDown(CGPoint(x: 1100, y: 810)))
    _ = session.handle(.mouseDragged(CGPoint(x: 1150, y: 830)))
    #expect(session.annotations.map(\.shape) == [.rectangle(CGRect(x: 1100, y: 810, width: 50, height: 20))])
    _ = session.handle(.shiftChanged(true))
    #expect(session.annotations.map(\.shape) == [.rectangle(CGRect(x: 1100, y: 810, width: 50, height: 50))])
    _ = session.handle(.mouseUp(CGPoint(x: 1150, y: 830)))
    #expect(session.history.annotations.map(\.shape) == [.rectangle(CGRect(x: 1100, y: 810, width: 50, height: 50))])
}

@Test func finishReturnsSelectionAndAnnotationsIncludingDraft() {
    var session = annotatingSession()
    _ = session.handle(.command(.selectTool(.line)))
    drag(&session, from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 810))
    _ = session.handle(.mouseDown(CGPoint(x: 1100, y: 820)))
    _ = session.handle(.mouseDragged(CGPoint(x: 1300, y: 820)))
    let outcome = session.handle(.command(.finish))
    let lines: [Shape] = [
        .line(from: CGPoint(x: 1100, y: 810), to: CGPoint(x: 1200, y: 810)),
        .line(from: CGPoint(x: 1100, y: 820), to: CGPoint(x: 1300, y: 820)),
    ]
    let annotations = lines.map { Annotation(shape: $0, swatch: .red, thickness: .medium) }
    #expect(outcome == .finish(selection: CGRect(x: 1000, y: 800, width: 400, height: 50), annotations: annotations))
}

@Test func finishDoesNothingBeforeASelection() {
    var session = makeSession()
    let outcome = session.handle(.command(.finish))
    #expect(outcome == nil)
    #expect(session.phase == .choosing(hover: nil))
}

/// Annotating a dragged Selection of (200, 200, 400, 300).
private func resizableSession() -> ScreenshotSession {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
    return session
}

@Test func draggingACornerMovesItsTwoEdges() {
    var session = resizableSession()
    drag(&session, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 150, y: 180))
    #expect(selected(session) == CGRect(x: 150, y: 180, width: 450, height: 320))
    #expect(session.history.annotations.isEmpty)
}

@Test func draggingAnEdgeMovesOnlyThatEdgeAndKeepsTheGrabOffset() {
    var session = resizableSession()
    _ = session.handle(.mouseDown(CGPoint(x: 602, y: 345)))
    #expect(session.activeHandle == .right)
    _ = session.handle(.mouseDragged(CGPoint(x: 702, y: 300)))
    _ = session.handle(.mouseUp(CGPoint(x: 702, y: 300)))
    #expect(selected(session) == CGRect(x: 200, y: 200, width: 500, height: 300))
    #expect(session.activeHandle == nil)
}

@Test func draggingPastTheOppositeEdgeFlips() {
    var session = resizableSession()
    _ = session.handle(.mouseDown(CGPoint(x: 400, y: 500)))
    _ = session.handle(.mouseDragged(CGPoint(x: 400, y: 300)))
    #expect(selected(session) == CGRect(x: 200, y: 200, width: 400, height: 100))
    _ = session.handle(.mouseDragged(CGPoint(x: 400, y: 120)))
    #expect(selected(session) == CGRect(x: 200, y: 120, width: 400, height: 80))
    _ = session.handle(.mouseUp(CGPoint(x: 400, y: 120)))
    #expect(selected(session) == CGRect(x: 200, y: 120, width: 400, height: 80))
}

@Test func pressingAwayFromTheHandlesDrawsAnAnnotation() {
    var session = resizableSession()
    drag(&session, from: CGPoint(x: 300, y: 300), to: CGPoint(x: 400, y: 400))
    let arrow = Annotation(shape: .arrow(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 400, y: 400)), swatch: .red, thickness: .medium)
    #expect(session.history.annotations == [arrow])
    #expect(selected(session) == CGRect(x: 200, y: 200, width: 400, height: 300))
}

@Test func resizingAChosenWindowMakesItAPlainArea() {
    var session = makeSession()
    let point = CGPoint(x: 150, y: 150)
    drag(&session, from: point, to: point)
    #expect(session.selectedWindow?.frame == frontWindow)

    _ = session.handle(.mouseDown(CGPoint(x: 400, y: 300)))
    #expect(session.selectedWindow?.frame == frontWindow)
    _ = session.handle(.mouseDragged(CGPoint(x: 450, y: 350)))
    _ = session.handle(.mouseUp(CGPoint(x: 450, y: 350)))
    #expect(selected(session) == CGRect(x: 100, y: 100, width: 350, height: 250))
    #expect(session.selectedWindow == nil)
}

@Test func handleHitPrefersCornersAndSkipsMiddlesOnShortSides() {
    let radius = ScreenshotSession.handleRadius
    let rect = CGRect(x: 0, y: 0, width: 3 * radius, height: 100)
    // Within reach of both the bottom-left corner and the bottom middle, which is nearer.
    #expect(SelectionHandle.hit(CGPoint(x: 7, y: 0), in: rect, radius: radius) == .bottomLeft)
    #expect(SelectionHandle.hit(CGPoint(x: 1, y: 50), in: rect, radius: radius) == .left)
    #expect(SelectionHandle.hit(CGPoint(x: 50, y: 50), in: rect, radius: radius) == nil)

    let narrow = CGRect(x: 0, y: 0, width: 20, height: 100)
    #expect(SelectionHandle.hit(CGPoint(x: 10, y: 0), in: narrow, radius: radius) == nil)
    #expect(SelectionHandle.hit(CGPoint(x: 10, y: 100), in: narrow, radius: radius) == nil)
}

@Test func grabbingAHoveredWindowsCornerResizesItFromTheWindowFrame() {
    var session = makeSession()
    _ = session.handle(.mouseMoved(CGPoint(x: 150, y: 150)))
    // Just outside the front window, over the window behind it: the corner's handle still holds the hover.
    let grab = CGPoint(x: 97, y: 98)
    _ = session.handle(.mouseMoved(grab))
    #expect(hovered(session) == frontWindow)
    _ = session.handle(.mouseDown(grab))
    #expect(session.activeHandle == .bottomLeft)
    _ = session.handle(.mouseDragged(CGPoint(x: 47, y: 48)))
    _ = session.handle(.mouseUp(CGPoint(x: 47, y: 48)))
    #expect(selected(session) == CGRect(x: 50, y: 50, width: 350, height: 250))
    #expect(session.selectedWindow == nil)
    #expect(session.activeHandle == nil)
}

@Test func grabbingAndReleasingAHoveredWindowsHandleSelectsTheWindow() {
    var session = makeSession()
    let grab = CGPoint(x: 398, y: 298)
    _ = session.handle(.mouseMoved(grab))
    drag(&session, from: grab, to: grab)
    #expect(selected(session) == frontWindow)
    #expect(session.selectedWindow?.frame == frontWindow)
    #expect(session.activeHandle == nil)
}

@Test func grabbingADesktopHandleResizesFromTheDisplay() {
    var session = makeSession()
    let grab = CGPoint(x: 1436, y: 896)
    _ = session.handle(.mouseMoved(grab))
    _ = session.handle(.mouseDown(grab))
    #expect(session.activeHandle == .topRight)
    _ = session.handle(.mouseDragged(CGPoint(x: 1000, y: 700)))
    _ = session.handle(.mouseUp(CGPoint(x: 1000, y: 700)))
    #expect(selected(session) == CGRect(x: 0, y: 0, width: 1004, height: 704))
    #expect(session.selectedWindow == nil)
}

/// The main display without a 70 pt Dock and a 25 pt menu bar.
private let usableMain = CGRect(x: 0, y: 70, width: 1440, height: 805)

@Test func handlesOfASelectionUnderTheDockSitInsideTheUsableArea() {
    var session = makeSession()
    session.handleArea = [usableMain]
    let selection = CGRect(x: 200, y: 20, width: 400, height: 300)
    let layout = session.handleLayout(for: selection)
    #expect(layout == CGRect(x: 200, y: 84, width: 400, height: 236))
    for handle in SelectionHandle.allCases {
        #expect(usableMain.contains(handle.point(in: layout)))
    }
}

@Test func draggingAClampedBottomHandleMovesTheRealBottomEdge() {
    var session = makeSession()
    session.handleArea = [usableMain]
    drag(&session, from: CGPoint(x: 200, y: 20), to: CGPoint(x: 600, y: 320))
    #expect(selected(session) == CGRect(x: 200, y: 20, width: 400, height: 300))
    _ = session.handle(.mouseDown(CGPoint(x: 401, y: 80)))
    #expect(session.activeHandle == .bottom)
    _ = session.handle(.mouseDragged(CGPoint(x: 401, y: 150)))
    _ = session.handle(.mouseUp(CGPoint(x: 401, y: 150)))
    #expect(selected(session) == CGRect(x: 200, y: 154, width: 400, height: 166))
}

@Test func handlesOfAWindowPokingOntoTheNextDisplayStayInsideItsOwnDisplay() {
    var session = makeSession()
    let usableSide = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    session.handleArea = [usableMain, usableSide]
    // Covers the whole main display and pokes 20 pt onto the side display, like a maximized window behind the Dock.
    let window = CGRect(x: 0, y: 0, width: 1460, height: 900)
    let layout = session.handleLayout(for: window)
    let clearance = ScreenshotSession.handleClearance - 1
    for handle in SelectionHandle.allCases {
        let point = handle.point(in: layout)
        #expect(usableMain.insetBy(dx: clearance, dy: clearance).contains(point))
    }
}

@Test func handlesStayAboveTheDockWithThreeDisplaysLikeTheOwnersDesk() {
    // Built-in display in the middle with an 82 pt Dock and a 33 pt menu bar, externals left (raised 50 pt) and right.
    let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let builtInUsable = CGRect(x: 0, y: 82, width: 1512, height: 867)
    let right = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let left = CGRect(x: -1920, y: 50, width: 1920, height: 1080)
    var session = ScreenshotSession(displays: [builtIn, right, left], windows: [], style: ToolStyle(), mouse: CGPoint(x: 700, y: 500))
    session.handleArea = [builtInUsable, right, left]
    // A maximized window running behind the Dock and poking onto the right display.
    let window = CGRect(x: 0, y: 0, width: 1530, height: 949)
    let layout = session.handleLayout(for: window)
    let clearance = ScreenshotSession.handleClearance - 1
    for handle in SelectionHandle.allCases {
        #expect(builtInUsable.insetBy(dx: clearance, dy: clearance).contains(handle.point(in: layout)))
    }
}

@Test func handlesKeepAWiderGapAboveTheDockThanAtAScreenEdge() {
    var session = makeSession()
    session.handleArea = [usableMain]
    let layout = session.handleLayout(for: mainDisplay)
    #expect(layout.minY == usableMain.minY + ScreenshotSession.barClearance)
    #expect(layout.maxY == usableMain.maxY - ScreenshotSession.barClearance)
    #expect(layout.minX == ScreenshotSession.handleClearance)
    #expect(layout.maxX == mainDisplay.maxX - ScreenshotSession.handleClearance)
}

@Test func aPressNearButNotOnACornerHandleStartsAMark() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
    let selection = CGRect(x: 200, y: 200, width: 400, height: 300)
    #expect(selected(session) == selection)
    _ = session.handle(.mouseDown(CGPoint(x: 207, y: 207)))
    #expect(session.activeHandle == nil)
    #expect(session.isDrawing)
    _ = session.handle(.mouseUp(CGPoint(x: 260, y: 260)))
    #expect(selected(session) == selection)
    #expect(session.history.annotations.count == 1)
}

@Test func aPressOnACornerHandleStillResizes() {
    var session = makeSession()
    drag(&session, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
    _ = session.handle(.mouseDown(CGPoint(x: 202, y: 202)))
    #expect(session.activeHandle == .bottomLeft)
}

// MARK: Text

/// Annotating (1000, 800, 400, 50) with the text Tool.
private func textSession() -> ScreenshotSession {
    var session = annotatingSession()
    _ = session.handle(.command(.selectTool(.text)))
    return session
}

private func click(_ session: inout ScreenshotSession, at point: CGPoint) {
    drag(&session, from: point, to: point)
}

/// Sends a key press the way the overlay does while a text is being typed.
private func press(_ session: inout ScreenshotSession, _ keyCode: UInt16, _ typed: String, command: Bool = false, shift: Bool = false) -> Outcome? {
    guard let input = Input.whileTyping(keyCode: keyCode, typed: typed, characters: typed.lowercased(), command: command, shift: shift) else {
        return nil
    }
    return session.handle(input)
}

/// A text the size its Thickness gives a new one.
private func text(_ string: String, at point: CGPoint, swatch: Swatch = .red, thickness: Thickness = .medium) -> Annotation {
    Annotation(shape: .text(string, at: point, size: thickness.fontSize), swatch: swatch, thickness: thickness)
}

private let textPoint = CGPoint(x: 1100, y: 840)

@Test func textSizesFollowThickness() {
    #expect(Thickness.thin.fontSize == 16)
    #expect(Thickness.medium.fontSize == 24)
    #expect(Thickness.thick.fontSize == 36)
}

@Test func typingThenReturnCommitsOneTextAnnotation() {
    var session = textSession()
    _ = session.handle(.command(.selectSwatch(.blue)))
    click(&session, at: textPoint)
    _ = session.handle(.typed("Hi"))
    #expect(session.history.annotations.isEmpty)
    #expect(session.annotations == [text("Hi", at: textPoint, swatch: .blue)])
    _ = press(&session, 36, "\r")
    #expect(session.history.annotations == [text("Hi", at: textPoint, swatch: .blue)])
    #expect(session.typingAnnotation == nil)
}

@Test func escDropsTheTextAndStaysInScreenshotMode() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("oops"))
    let outcome = press(&session, 53, "\u{1b}")
    #expect(outcome == nil)
    #expect(session.typingAnnotation == nil)
    #expect(session.history.annotations.isEmpty)
    #expect(selected(session) == CGRect(x: 1000, y: 800, width: 400, height: 50))
}

@Test func shiftReturnStartsANewLine() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = press(&session, 0, "a")
    _ = press(&session, 36, "\r", shift: true)
    _ = press(&session, 11, "b")
    _ = press(&session, 36, "\r")
    #expect(session.history.annotations == [text("a\nb", at: textPoint)])
}

@Test func deleteRemovesTheLastCharacter() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("abc"))
    _ = press(&session, 51, "\u{7f}")
    #expect(session.typingAnnotation == text("ab", at: textPoint))
    _ = session.handle(.deleteBackward)
    _ = session.handle(.deleteBackward)
    _ = session.handle(.deleteBackward)
    #expect(session.typingAnnotation == text("", at: textPoint))
}

@Test func clickingElsewhereCommitsAndStartsANewText() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("one"))
    let second = CGPoint(x: 1300, y: 830)
    click(&session, at: second)
    _ = session.handle(.typed("two"))
    #expect(session.history.annotations == [text("one", at: textPoint)])
    #expect(session.typingAnnotation == text("two", at: second))

    // Outside the Selection a press only commits.
    click(&session, at: CGPoint(x: 500, y: 500))
    #expect(session.history.annotations == [text("one", at: textPoint), text("two", at: second)])
    #expect(session.typingAnnotation == nil)
}

@Test func finishingWhileTypingIncludesTheText() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("done"))
    let outcome = press(&session, 8, "c", command: true)
    #expect(outcome == .finish(selection: CGRect(x: 1000, y: 800, width: 400, height: 50), annotations: [text("done", at: textPoint)]))
}

@Test func lettersWhileTypingDoNotSwitchToolsOrTakeTheDisplay() {
    var session = textSession()
    click(&session, at: textPoint)
    for (keyCode, letter) in [(UInt16(0), "a"), (3, "f"), (15, "r"), (31, "o")] {
        _ = press(&session, keyCode, letter)
    }
    #expect(session.style.tool == .text)
    #expect(selected(session) == CGRect(x: 1000, y: 800, width: 400, height: 50))
    #expect(session.typingAnnotation == text("afro", at: textPoint))
}

@Test func switchingToolCommitsTheText() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("note"))
    _ = session.handle(.command(.selectTool(.arrow)))
    #expect(session.history.annotations == [text("note", at: textPoint)])
    #expect(session.typingAnnotation == nil)
}

@Test func blankTextIsNeverCommitted() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = press(&session, 36, "\r")
    click(&session, at: textPoint)
    _ = session.handle(.typed(" \n "))
    click(&session, at: CGPoint(x: 1300, y: 830))
    _ = session.handle(.command(.selectTool(.pen)))
    #expect(session.history.annotations.isEmpty)
}

@Test func undoRemovesTheWholeText() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("hello"))
    _ = press(&session, 36, "\r")
    let undo = press(&session, 6, "z", command: true)
    #expect(undo == nil)
    #expect(session.history.annotations.isEmpty)
    let redo = press(&session, 6, "Z", command: true, shift: true)
    #expect(redo == nil)
    #expect(session.history.annotations == [text("hello", at: textPoint)])
}

@Test func undoWhileTypingDropsOnlyTheTextBeingTyped() {
    var session = textSession()
    click(&session, at: textPoint)
    _ = session.handle(.typed("kept"))
    _ = session.handle(.commitText)
    click(&session, at: CGPoint(x: 1300, y: 830))
    _ = session.handle(.typed("dropped"))
    let undo = session.handle(.command(.undo))
    #expect(undo == nil)
    #expect(session.typingAnnotation == nil)
    #expect(session.history.annotations == [text("kept", at: textPoint)])
}

// MARK: Picking text

/// `string` typed at `point` with the text Tool and committed, so it is picked.
private func placedTextSession(_ string: String = "Hi", at point: CGPoint = textPoint) -> ScreenshotSession {
    var session = textSession()
    click(&session, at: point)
    _ = session.handle(.typed(string))
    _ = session.handle(.commitText)
    return session
}

private func textLayout(_ annotation: Annotation?) -> (string: String, origin: CGPoint, size: CGFloat)? {
    guard case .text(let string, let origin, let size)? = annotation?.shape else { return nil }
    return (string, origin, size)
}

private func isNear(_ a: CGFloat, _ b: CGFloat) -> Bool {
    abs(a - b) < 0.001
}

/// A whole-point press in the middle of the picked box, away from its handles.
private func middle(of frame: CGRect) -> CGPoint {
    CGPoint(x: frame.midX.rounded(), y: frame.midY.rounded())
}

private func key(_ keyCode: UInt16, _ characters: String) -> Input? {
    Command.from(keyCode: keyCode, characters: characters, command: false, shift: false).map { Input.command($0) }
}

@Test func committingATextPicksItInABoxAroundItsBounds() throws {
    let session = placedTextSession()
    #expect(session.pickedAnnotation == 0)
    let frame = try #require(session.pickedFrame)
    let bounds = AnnotationRenderer.textBounds("Hi", at: textPoint, size: 24)
    #expect(isNear(bounds.minX, textPoint.x) && isNear(bounds.maxY, textPoint.y))
    #expect(bounds.width > 0 && bounds.height > 24)
    #expect(frame == bounds.insetBy(dx: -ScreenshotSession.pickPadding, dy: -ScreenshotSession.pickPadding))
}

@Test func clickingAPlacedTextPicksItWithAnyTool() throws {
    var session = placedTextSession()
    let inside = middle(of: try #require(session.pickedFrame))
    _ = session.handle(.command(.selectTool(.arrow)))
    click(&session, at: CGPoint(x: 1300, y: 820))
    #expect(session.pickedAnnotation == nil)
    click(&session, at: inside)
    #expect(session.pickedAnnotation == 0)

    // With the text Tool too, and it starts no new text.
    _ = session.handle(.command(.selectTool(.text)))
    _ = session.handle(.command(.escape))
    #expect(session.pickedAnnotation == nil)
    click(&session, at: inside)
    #expect(session.pickedAnnotation == 0)
    #expect(session.typingAnnotation == nil)
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
}

@Test func pressingAwayFromThePickedTextUnpicksItAndDraws() {
    var session = placedTextSession()
    _ = session.handle(.command(.selectTool(.arrow)))
    drag(&session, from: CGPoint(x: 1300, y: 810), to: CGPoint(x: 1350, y: 840))
    #expect(session.pickedAnnotation == nil)
    #expect(session.history.annotations.map(\.shape) == [
        .text("Hi", at: textPoint, size: 24),
        .arrow(from: CGPoint(x: 1300, y: 810), to: CGPoint(x: 1350, y: 840)),
    ])
}

@Test func draggingInsideThePickedTextMovesItByTheDragAsOneStep() throws {
    var session = placedTextSession()
    let press = middle(of: try #require(session.pickedFrame))
    let end = CGPoint(x: press.x + 30, y: press.y - 5)
    let moved = text("Hi", at: CGPoint(x: textPoint.x + 30, y: textPoint.y - 5))
    _ = session.handle(.mouseDown(press))
    #expect(session.isMovingPicked)
    #expect(session.activeHandle == nil)
    _ = session.handle(.mouseDragged(end))
    #expect(session.annotations == [moved])
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    _ = session.handle(.mouseUp(end))
    #expect(session.history.annotations == [moved])
    #expect(session.pickedAnnotation == 0)
    #expect(!session.isMovingPicked)

    let undo = session.handle(.command(.undo))
    #expect(undo == nil)
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    #expect(session.pickedAnnotation == 0)
    _ = session.handle(.command(.redo))
    #expect(session.history.annotations == [moved])
}

@Test func aClickOnThePickedTextAddsNoStep() throws {
    var session = placedTextSession()
    click(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations.isEmpty)
    #expect(session.pickedAnnotation == nil)
}

@Test func draggingACornerScalesTheTextKeepingTheOppositeCorner() throws {
    var session = placedTextSession()
    let frame = try #require(session.pickedFrame)
    let before = AnnotationRenderer.textBounds("Hi", at: textPoint, size: 24)

    // The bottom-right handle, dragged on to twice its distance from the top-left corner.
    let press = CGPoint(x: frame.maxX, y: frame.minY)
    _ = session.handle(.mouseDown(press))
    #expect(session.activeHandle == .bottomRight)
    let end = CGPoint(x: press.x + before.width, y: press.y - before.height)
    _ = session.handle(.mouseDragged(end))
    _ = session.handle(.mouseUp(end))
    let grown = try #require(textLayout(session.history.annotations.first))
    #expect(isNear(grown.size, 48))
    #expect(isNear(grown.origin.x, textPoint.x) && isNear(grown.origin.y, textPoint.y))
    #expect(session.activeHandle == nil)

    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    _ = session.handle(.command(.redo))
    #expect(textLayout(session.history.annotations.first).map { isNear($0.size, 48) } == true)
}

@Test func draggingTheTopLeftCornerInShrinksTheTextTowardItsBottomRight() throws {
    var session = placedTextSession()
    let frame = try #require(session.pickedFrame)
    let before = AnnotationRenderer.textBounds("Hi", at: textPoint, size: 24)
    let press = CGPoint(x: frame.minX, y: frame.maxY)
    drag(&session, from: press, to: CGPoint(x: press.x + before.width / 2, y: press.y - before.height / 2))
    let shrunk = try #require(textLayout(session.history.annotations.first))
    #expect(isNear(shrunk.size, 12))
    let after = AnnotationRenderer.textBounds("Hi", at: shrunk.origin, size: shrunk.size)
    #expect(isNear(after.maxX, before.maxX) && isNear(after.minY, before.minY))
}

@Test func draggingAnEdgeScalesTheTextKeepingTheOppositeEdgesMiddle() throws {
    var session = placedTextSession()
    let frame = try #require(session.pickedFrame)
    let before = AnnotationRenderer.textBounds("Hi", at: textPoint, size: 24)
    let press = CGPoint(x: frame.maxX, y: frame.midY)
    drag(&session, from: press, to: CGPoint(x: press.x + before.width, y: press.y + 7))
    let grown = try #require(textLayout(session.history.annotations.first))
    #expect(isNear(grown.size, 48))
    let after = AnnotationRenderer.textBounds("Hi", at: grown.origin, size: grown.size)
    #expect(isNear(after.minX, before.minX) && isNear(after.midY, before.midY))
}

@Test func resizingStopsAtTheSmallestAndLargestFontSize() throws {
    var session = placedTextSession()
    let frame = try #require(session.pickedFrame)
    let press = CGPoint(x: frame.maxX, y: frame.minY)
    drag(&session, from: press, to: CGPoint(x: press.x + 5000, y: press.y - 5000))
    #expect(textLayout(session.history.annotations.first)?.size == Shape.textSizes.upperBound)

    // Past the opposite corner.
    let large = try #require(session.pickedFrame)
    let corner = CGPoint(x: large.maxX, y: large.minY)
    drag(&session, from: corner, to: CGPoint(x: large.minX - 500, y: large.maxY + 500))
    #expect(textLayout(session.history.annotations.first)?.size == Shape.textSizes.lowerBound)
}

@Test func deleteRemovesThePickedTextAsOneStep() throws {
    var session = placedTextSession()
    _ = session.handle(try #require(key(51, "\u{7f}")))
    #expect(session.history.annotations.isEmpty)
    #expect(session.pickedAnnotation == nil)
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    _ = session.handle(.command(.redo))
    #expect(session.history.annotations.isEmpty)

    // With nothing picked, Delete removes nothing.
    _ = session.handle(.command(.selectTool(.arrow)))
    drag(&session, from: CGPoint(x: 1300, y: 810), to: CGPoint(x: 1350, y: 840))
    _ = session.handle(try #require(key(51, "\u{7f}")))
    #expect(session.history.annotations.count == 1)
}

@Test func escUnpicksTheTextBeforeLeavingScreenshotMode() throws {
    var session = placedTextSession()
    let first = session.handle(try #require(key(53, "\u{1b}")))
    #expect(first == nil)
    #expect(session.pickedAnnotation == nil)
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    #expect(selected(session) == CGRect(x: 1000, y: 800, width: 400, height: 50))
    let second = session.handle(try #require(key(53, "\u{1b}")))
    #expect(second == .cancel)
}

@Test func theToolbarsCloseButtonLeavesEvenWithATextPicked() {
    var session = placedTextSession()
    let outcome = session.handle(.command(.cancel))
    #expect(outcome == .cancel)
}

@Test func selectionHandlesDoNotTakeAPressInsideThePickedText() throws {
    // The Selection's top middle handle, at (1200, 850), falls inside the text's box.
    let start = CGPoint(x: 1180, y: 848)
    var session = placedTextSession("Hello there", at: start)
    let frame = try #require(session.pickedFrame)
    let press = CGPoint(x: 1200, y: 849)
    #expect(frame.contains(press))
    #expect(SelectionHandle.hit(press, in: frame, radius: ScreenshotSession.handleRadius) == nil)
    drag(&session, from: press, to: CGPoint(x: 1200, y: 830))
    #expect(selected(session) == CGRect(x: 1000, y: 800, width: 400, height: 50))
    #expect(session.history.annotations == [text("Hello there", at: CGPoint(x: 1180, y: 829))])

    // Away from the text, the Selection's handles still resize it.
    drag(&session, from: CGPoint(x: 1400, y: 800), to: CGPoint(x: 1420, y: 790))
    #expect(selected(session) == CGRect(x: 1000, y: 790, width: 420, height: 60))
}

// MARK: Editing text

/// A double-click as the overlay sends it: a plain click, then the second press in place of its mouseDown.
private func doubleClick(_ session: inout ScreenshotSession, at point: CGPoint) {
    click(&session, at: point)
    _ = session.handle(.doubleClick(point))
    _ = session.handle(.mouseUp(point))
}

private let secondTextPoint = CGPoint(x: 1300, y: 830)

@Test func doubleClickingAPlacedTextTypesIntoItWithAnyTool() throws {
    var session = placedTextSession()
    let inside = middle(of: try #require(session.pickedFrame))
    _ = session.handle(.command(.selectTool(.arrow)))
    doubleClick(&session, at: inside)
    #expect(session.typingAnnotation == text("Hi", at: textPoint))
    #expect(session.pickedAnnotation == nil)
    // Shown once, in place of the original.
    #expect(session.annotations == [text("Hi", at: textPoint)])
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    _ = press(&session, 7, "x")
    #expect(session.annotations == [text("Hix", at: textPoint)])
    #expect(session.style.tool == .arrow)
}

@Test func returnReplacesTheEditedTextInPlaceAsOneStep() {
    var session = placedTextSession("one")
    click(&session, at: secondTextPoint)
    _ = session.handle(.typed("two"))
    _ = session.handle(.commitText)
    doubleClick(&session, at: middle(of: AnnotationRenderer.textBounds("one", at: textPoint, size: 24)))
    _ = press(&session, 51, "\u{7f}")
    _ = press(&session, 0, "a")
    _ = press(&session, 36, "\r")
    #expect(session.typingAnnotation == nil)
    #expect(session.history.annotations == [text("ona", at: textPoint), text("two", at: secondTextPoint)])
    // Picked again, like a freshly committed text.
    #expect(session.pickedAnnotation == 0)

    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("one", at: textPoint), text("two", at: secondTextPoint)])
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("one", at: textPoint)])
}

@Test func escPutsTheEditedTextBackAsItWasWithNoStep() throws {
    var session = placedTextSession()
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = press(&session, 51, "\u{7f}")
    _ = press(&session, 7, "x")
    _ = session.handle(.command(.selectSwatch(.green)))
    let outcome = press(&session, 53, "\u{1b}")
    #expect(outcome == nil)
    #expect(session.typingAnnotation == nil)
    #expect(session.annotations == [text("Hi", at: textPoint)])
    #expect(session.pickedAnnotation == 0)
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations.isEmpty)
}

@Test func editingKeepsTheTextsOwnSizeAndColorAndAnUnchangedCommitAddsNoStep() throws {
    var session = textSession()
    _ = session.handle(.command(.selectSwatch(.blue)))
    _ = session.handle(.command(.selectThickness(.thin)))
    click(&session, at: textPoint)
    _ = session.handle(.typed("Hi"))
    _ = session.handle(.commitText)
    // Grown by its bottom-right corner from 16 to 32 pt.
    let frame = try #require(session.pickedFrame)
    let before = AnnotationRenderer.textBounds("Hi", at: textPoint, size: 16)
    let corner = CGPoint(x: frame.maxX, y: frame.minY)
    drag(&session, from: corner, to: CGPoint(x: corner.x + before.width, y: corner.y - before.height))
    let grown = try #require(textLayout(session.history.annotations.first))
    #expect(isNear(grown.size, 32))

    _ = session.handle(.command(.selectSwatch(.red)))
    _ = session.handle(.command(.selectThickness(.thick)))
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    let editing = try #require(session.typingAnnotation)
    #expect(editing.swatch == .blue)
    #expect(editing.thickness == .thin)
    #expect(textLayout(editing).map { $0.string == "Hi" && isNear($0.size, 32) } == true)
    #expect(textLayout(editing)?.origin == grown.origin)

    _ = press(&session, 36, "\r")
    #expect(session.pickedAnnotation == 0)
    // The last step is still the resize.
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("Hi", at: textPoint, swatch: .blue, thickness: .thin)])
}

@Test func changingColorOrThicknessWhileEditingRestylesTheText() throws {
    var session = placedTextSession()
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = session.handle(.command(.selectSwatch(.green)))
    #expect(session.typingAnnotation == text("Hi", at: textPoint, swatch: .green))
    _ = session.handle(.command(.selectThickness(.thick)))
    #expect(session.typingAnnotation == text("Hi", at: textPoint, swatch: .green, thickness: .thick))
    _ = press(&session, 36, "\r")
    #expect(session.history.annotations == [text("Hi", at: textPoint, swatch: .green, thickness: .thick)])
    _ = session.handle(.command(.undo))
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
}

@Test func emptyingTheEditedTextRemovesItAsOneStep() throws {
    var session = placedTextSession()
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = press(&session, 51, "\u{7f}")
    _ = press(&session, 51, "\u{7f}")
    #expect(session.annotations == [text("", at: textPoint)])
    _ = press(&session, 36, "\r")
    #expect(session.history.annotations.isEmpty)
    #expect(session.annotations.isEmpty)
    #expect(session.pickedAnnotation == nil)
    let undo = session.handle(.command(.undo))
    #expect(undo == nil)
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
}

@Test func clickingElsewhereCommitsTheEdit() throws {
    var session = placedTextSession()
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = session.handle(.typed("!"))
    click(&session, at: secondTextPoint)
    #expect(session.history.annotations == [text("Hi!", at: textPoint)])
    #expect(session.typingAnnotation == text("", at: secondTextPoint))
}

@Test func undoWhileEditingTakesBackTheEditAndRedoBringsItBack() throws {
    var session = placedTextSession()
    doubleClick(&session, at: middle(of: try #require(session.pickedFrame)))
    _ = session.handle(.typed("!"))
    let undo = press(&session, 6, "z", command: true)
    #expect(undo == nil)
    #expect(session.typingAnnotation == nil)
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
    _ = session.handle(.command(.redo))
    #expect(session.history.annotations == [text("Hi!", at: textPoint)])
}

@Test func theSecondPressOfADoubleClickDoesNotMoveTheText() throws {
    var session = placedTextSession()
    let inside = middle(of: try #require(session.pickedFrame))
    let nudged = CGPoint(x: inside.x + 3, y: inside.y - 2)
    click(&session, at: inside)
    _ = session.handle(.doubleClick(inside))
    #expect(!session.isMovingPicked)
    _ = session.handle(.mouseDragged(nudged))
    _ = session.handle(.mouseUp(nudged))
    #expect(session.annotations == [text("Hi", at: textPoint)])
    _ = press(&session, 36, "\r")
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
}

@Test func aDoubleClickAwayFromAnyTextIsAPlainPress() {
    var session = placedTextSession()
    doubleClick(&session, at: secondTextPoint)
    #expect(session.typingAnnotation == text("", at: secondTextPoint))
    #expect(session.history.annotations == [text("Hi", at: textPoint)])
}
