/// The placed Annotations, with undo and redo. Every change is one step.
public struct AnnotationHistory: Equatable, Sendable {
    public private(set) var annotations: [Annotation] = []
    /// What `annotations` was before each step, oldest first.
    private var past: [[Annotation]] = []
    /// What each undone step left, most recently undone last.
    private var future: [[Annotation]] = []

    public init() {}

    public mutating func add(_ annotation: Annotation) {
        record(annotations + [annotation])
    }

    public mutating func replace(at index: Int, with annotation: Annotation) {
        var next = annotations
        next[index] = annotation
        record(next)
    }

    public mutating func remove(at index: Int) {
        var next = annotations
        next.remove(at: index)
        record(next)
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = past.popLast() else { return false }
        future.append(annotations)
        annotations = previous
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = future.popLast() else { return false }
        past.append(annotations)
        annotations = next
        return true
    }

    private mutating func record(_ next: [Annotation]) {
        past.append(annotations)
        annotations = next
        future.removeAll()
    }
}
