import CoreGraphics
import Testing
import ZShotCore

private let origin = CGPoint(x: 100, y: 100)

private func isClose(_ a: CGPoint, _ b: CGPoint) -> Bool {
    abs(a.x - b.x) < 0.0001 && abs(a.y - b.y) < 0.0001
}

@Test func shiftSnapsLinesToNearest45DegreesKeepingLength() {
    let nearlyRight = Geometry.snapped45(from: origin, to: CGPoint(x: 200, y: 110))
    #expect(isClose(nearlyRight, CGPoint(x: 100 + (10_100.0).squareRoot(), y: 100)))

    let nearlyDiagonal = Geometry.snapped45(from: origin, to: CGPoint(x: 150, y: 140))
    let length = (50.0 * 50.0 + 40.0 * 40.0).squareRoot()
    let leg = length / 2.0.squareRoot()
    #expect(isClose(nearlyDiagonal, CGPoint(x: 100 + leg, y: 100 + leg)))

    let nearlyDown = Geometry.snapped45(from: origin, to: CGPoint(x: 95, y: 20))
    #expect(nearlyDown.x == 100)
}

@Test func shiftMakesSquaresFromTheLargerSideKeepingDirection() {
    #expect(Geometry.squared(from: origin, to: CGPoint(x: 150, y: 120)) == CGPoint(x: 150, y: 150))
    #expect(Geometry.squared(from: origin, to: CGPoint(x: 80, y: 30)) == CGPoint(x: 30, y: 30))
    #expect(Geometry.squared(from: origin, to: CGPoint(x: 130, y: 60)) == CGPoint(x: 140, y: 60))
}

@Test func constrainedShapes() {
    let end = CGPoint(x: 160, y: 120)
    guard case .ellipse(let circle) = Shape.make(tool: .circle, start: origin, end: end, constrained: true) else {
        Issue.record("expected an ellipse")
        return
    }
    #expect(abs(circle.width - circle.height) < 0.001)
    #expect(passesThrough(circle, origin))
    #expect(passesThrough(circle, CGPoint(x: 160, y: 160)))
    #expect(Shape.make(tool: .rectangle, start: origin, end: end, constrained: false) == .rectangle(CGRect(x: 100, y: 100, width: 60, height: 20)))
    #expect(Shape.make(tool: .line, start: origin, end: CGPoint(x: 100, y: 150), constrained: true) == .line(from: origin, to: CGPoint(x: 100, y: 150)))
}

@Test func historyUndoRedo() {
    let first = Annotation(shape: .line(from: .zero, to: origin), swatch: .red, thickness: .thin)
    let second = Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 5, height: 5)), swatch: .blue, thickness: .thick)
    var history = AnnotationHistory()
    let undidEmpty = history.undo()
    #expect(undidEmpty == false)
    history.add(first)
    history.add(second)
    let undid = history.undo()
    #expect(undid)
    #expect(history.annotations == [first])
    let redid = history.redo()
    #expect(redid)
    #expect(history.annotations == [first, second])
    let redidPastEnd = history.redo()
    #expect(redidPastEnd == false)
}

@Test func addingAfterUndoClearsRedo() {
    let first = Annotation(shape: .line(from: .zero, to: origin), swatch: .red, thickness: .thin)
    let second = Annotation(shape: .line(from: origin, to: .zero), swatch: .green, thickness: .thin)
    var history = AnnotationHistory()
    history.add(first)
    history.undo()
    history.add(second)
    let redid = history.redo()
    #expect(redid == false)
    #expect(history.annotations == [second])
}

@Test func replacingAndRemovingAreEachOneUndoableStep() {
    let first = Annotation(shape: .text("a", at: origin, size: 24), swatch: .red, thickness: .medium)
    let second = Annotation(shape: .line(from: origin, to: .zero), swatch: .green, thickness: .thin)
    let moved = Annotation(shape: .text("a", at: CGPoint(x: 150, y: 90), size: 24), swatch: .red, thickness: .medium)
    var history = AnnotationHistory()
    history.add(first)
    history.add(second)
    history.replace(at: 0, with: moved)
    #expect(history.annotations == [moved, second])
    history.remove(at: 1)
    #expect(history.annotations == [moved])

    history.undo()
    #expect(history.annotations == [moved, second])
    history.undo()
    #expect(history.annotations == [first, second])
    history.redo()
    #expect(history.annotations == [moved, second])

    history.replace(at: 1, with: first)
    let redid = history.redo()
    #expect(redid == false)
    #expect(history.annotations == [moved, first])
}

private func passesThrough(_ ellipse: CGRect, _ point: CGPoint) -> Bool {
    let dx = (point.x - ellipse.midX) / (ellipse.width / 2)
    let dy = (point.y - ellipse.midY) / (ellipse.height / 2)
    return abs(dx * dx + dy * dy - 1) < 0.001
}

@Test func circleOutlineRunsThroughThePressAndThePointer() {
    let press = CGPoint(x: 100, y: 100)
    let pointer = CGPoint(x: 180, y: 140)
    guard case .ellipse(let ellipse) = Shape.make(tool: .circle, start: press, end: pointer, constrained: false) else {
        Issue.record("expected an ellipse")
        return
    }
    #expect(passesThrough(ellipse, press))
    #expect(passesThrough(ellipse, pointer))
    #expect(ellipse.midX == 140 && ellipse.midY == 120)
}
