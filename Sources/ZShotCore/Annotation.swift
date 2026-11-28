import CoreGraphics

public enum Tool: String, CaseIterable, Sendable {
    case arrow, line, pen, rectangle, circle, text
}

public enum Swatch: String, CaseIterable, Sendable {
    case red, yellow, green, blue, black, white

    public var rgba: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        switch self {
        case .red: return (1.0, 0.23, 0.19, 1)
        case .yellow: return (1.0, 0.8, 0.0, 1)
        case .green: return (0.2, 0.78, 0.35, 1)
        case .blue: return (0.0, 0.48, 1.0, 1)
        case .black: return (0, 0, 0, 1)
        case .white: return (1, 1, 1, 1)
        }
    }

    public var cgColor: CGColor {
        let c = rgba
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

public enum Thickness: String, CaseIterable, Sendable {
    case thin, medium, thick

    public var lineWidth: CGFloat {
        switch self {
        case .thin: return 2
        case .medium: return 4
        case .thick: return 8
        }
    }

    /// The text Tool's font size in points.
    public var fontSize: CGFloat {
        switch self {
        case .thin: return 16
        case .medium: return 24
        case .thick: return 36
        }
    }
}

public struct ToolStyle: Equatable, Sendable {
    public var tool: Tool
    public var swatch: Swatch
    public var thickness: Thickness

    public init(tool: Tool = .arrow, swatch: Swatch = .red, thickness: Thickness = .medium) {
        self.tool = tool
        self.swatch = swatch
        self.thickness = thickness
    }
}

public enum Shape: Equatable, Sendable {
    case arrow(from: CGPoint, to: CGPoint)
    case line(from: CGPoint, to: CGPoint)
    case pen([CGPoint])
    case rectangle(CGRect)
    case ellipse(CGRect)
    /// Lines split at "\n" and laid out downward from `at`, the text's top-left corner. `size` is the font size in points.
    case text(String, at: CGPoint, size: CGFloat)

    /// The font sizes a text can be resized to.
    public static let textSizes: ClosedRange<CGFloat> = 8...200

    /// Pen strokes need every point, so for `.pen` this only covers the first segment.
    /// Text is typed, not dragged, so it starts empty, at the default Thickness's size.
    public static func make(tool: Tool, start: CGPoint, end: CGPoint, constrained: Bool) -> Shape {
        switch tool {
        case .arrow:
            return .arrow(from: start, to: constrained ? Geometry.snapped45(from: start, to: end) : end)
        case .line:
            return .line(from: start, to: constrained ? Geometry.snapped45(from: start, to: end) : end)
        case .pen:
            return .pen(start == end ? [start] : [start, end])
        case .rectangle:
            return .rectangle(Geometry.rect(from: start, to: constrained ? Geometry.squared(from: start, to: end) : end))
        case .circle:
            // The ellipse passes through the press point and the pointer, so its edge stays under the cursor the way a
            // rectangle's corner does. Same center as the drag box, radii grown by √2.
            let box = Geometry.rect(from: start, to: constrained ? Geometry.squared(from: start, to: end) : end)
            let grow = (CGFloat(2).squareRoot() - 1) / 2
            return .ellipse(box.insetBy(dx: -box.width * grow, dy: -box.height * grow))
        case .text:
            return .text("", at: start, size: ToolStyle().thickness.fontSize)
        }
    }

    public var isDegenerate: Bool {
        switch self {
        case .arrow(let from, let to), .line(let from, let to):
            return from == to
        case .pen(let points):
            return points.count < 2
        case .rectangle(let rect), .ellipse(let rect):
            return rect.width == 0 || rect.height == 0
        case .text(let text, _, _):
            return text.allSatisfy(\.isWhitespace)
        }
    }

    // A placed Annotation is picked, moved, and resized through `bounds`, `moved(by:)`, and `scaled(by:keeping:)`.
    // Only text has bounds so far, so only text can be picked. Another kind adopts this by giving it bounds and a scale.

    /// The box a placed Annotation is picked and grabbed by. Nil for kinds that cannot be picked yet.
    public var bounds: CGRect? {
        switch self {
        case .text(let text, let origin, let size):
            return AnnotationRenderer.textBounds(text, at: origin, size: size)
        case .arrow, .line, .pen, .rectangle, .ellipse:
            return nil
        }
    }

    public func moved(by delta: CGVector) -> Shape {
        func move(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + delta.dx, y: point.y + delta.dy) }
        switch self {
        case .arrow(let from, let to): return .arrow(from: move(from), to: move(to))
        case .line(let from, let to): return .line(from: move(from), to: move(to))
        case .pen(let points): return .pen(points.map(move))
        case .rectangle(let rect): return .rectangle(rect.offsetBy(dx: delta.dx, dy: delta.dy))
        case .ellipse(let rect): return .ellipse(rect.offsetBy(dx: delta.dx, dy: delta.dy))
        case .text(let text, let origin, let size): return .text(text, at: move(origin), size: size)
        }
    }

    /// Scaled by `factor`, with `anchor`'s point on its bounds staying where it is. A text's font size stays within `textSizes`.
    /// Kinds without bounds stay as they are.
    public func scaled(by factor: CGFloat, keeping anchor: SelectionHandle) -> Shape {
        switch self {
        case .text(let text, let origin, let size):
            let clamped = min(max(size * factor, Self.textSizes.lowerBound), Self.textSizes.upperBound)
            let sized = Shape.text(text, at: origin, size: clamped)
            // Measured again rather than multiplied: the system font's spacing changes with its size, so width is not linear.
            guard let before = bounds, let after = sized.bounds else { return self }
            let fixed = anchor.point(in: before)
            let drifted = anchor.point(in: after)
            return sized.moved(by: CGVector(dx: fixed.x - drifted.x, dy: fixed.y - drifted.y))
        case .arrow, .line, .pen, .rectangle, .ellipse:
            return self
        }
    }
}

public struct Annotation: Equatable, Sendable {
    public var shape: Shape
    public var swatch: Swatch
    public var thickness: Thickness

    public init(shape: Shape, swatch: Swatch, thickness: Thickness) {
        self.shape = shape
        self.swatch = swatch
        self.thickness = thickness
    }
}

/// An Annotation still being dragged out. Pen keeps every point; other tools keep the start and the latest point.
public struct Draft: Equatable, Sendable {
    public let style: ToolStyle
    public private(set) var points: [CGPoint]

    public init(style: ToolStyle, start: CGPoint) {
        self.style = style
        self.points = [start]
    }

    public mutating func extend(to point: CGPoint) {
        guard let last = points.last, last != point else { return }
        if style.tool == .pen {
            points.append(point)
        } else {
            points = [points[0], point]
        }
    }

    public func annotation(constrained: Bool) -> Annotation {
        let shape: Shape
        if style.tool == .pen {
            shape = .pen(points)
        } else {
            shape = Shape.make(tool: style.tool, start: points[0], end: points[points.count - 1], constrained: constrained)
        }
        return Annotation(shape: shape, swatch: style.swatch, thickness: style.thickness)
    }
}
