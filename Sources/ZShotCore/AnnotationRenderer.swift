import CoreGraphics
import CoreText
import Foundation

public enum AnnotationRenderer {
    private static let arrowHalfAngle = 28.0 * Double.pi / 180
    /// The sizes every new text starts at, built once. A resized text builds its font on each draw.
    private static let fonts: [CGFloat: CTFont] = Dictionary(
        uniqueKeysWithValues: Thickness.allCases.map { ($0.fontSize, semiboldSystemFont(size: $0.fontSize)) })

    /// One line of a text, with where its baseline starts.
    private struct TextLine {
        let line: CTLine
        let origin: CGPoint
    }

    /// Draws in the context's current user space, which callers set up as global points.
    public static func draw(_ annotations: [Annotation], in context: CGContext) {
        for annotation in annotations {
            draw(annotation, in: context)
        }
    }

    private static func draw(_ annotation: Annotation, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let color = annotation.swatch.cgColor
        let width = annotation.thickness.lineWidth
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.shape {
        case .line(let from, let to):
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        case .pen(let points):
            guard let first = points.first else { return }
            context.move(to: first)
            for point in points.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
        case .rectangle(let rect):
            context.stroke(rect)
        case .ellipse(let rect):
            context.strokeEllipse(in: rect)
        case .arrow(let from, let to):
            drawArrow(from: from, to: to, width: width, in: context)
        case .text(let text, let origin, let size):
            // The text matrix is not part of the graphics state, and AppKit may leave one set.
            context.textMatrix = .identity
            for line in layOut(text, at: origin, font: font(size: size), color: color) {
                context.textPosition = line.origin
                CTLineDraw(line.line, context)
            }
        }
    }

    /// A thin bar after the last character of a text being typed. Only the live canvas draws it, never the Screenshot.
    public static func drawCaret(after annotation: Annotation, in context: CGContext) {
        guard case .text(let text, let origin, let size) = annotation.shape else { return }
        let font = font(size: size)
        guard let last = layOut(text, at: origin, font: font, color: nil).last else { return }
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let width = max(1.5, size / 16)
        let x = last.origin.x + CGFloat(CTLineGetTypographicBounds(last.line, nil, nil, nil)) + 1
        context.saveGState()
        context.setFillColor(annotation.swatch.cgColor)
        context.fill(CGRect(x: x, y: last.origin.y - descent, width: width, height: ascent + descent))
        context.restoreGState()
    }

    /// The box a text takes up as drawn: from its top-left corner across its widest line, down to its last line's descent.
    public static func textBounds(_ text: String, at origin: CGPoint, size: CGFloat) -> CGRect {
        let font = font(size: size)
        let lines = layOut(text, at: origin, font: font, color: nil)
        let width = lines.map { CGFloat(CTLineGetTypographicBounds($0.line, nil, nil, nil)) }.max() ?? 0
        let bottom = (lines.last?.origin.y ?? origin.y) - CTFontGetDescent(font)
        return CGRect(x: origin.x, y: bottom, width: width, height: origin.y - bottom)
    }

    /// Lines run downward from `origin`, the text's top-left corner: the first baseline sits one ascent below it.
    /// Measuring needs no `color`.
    private static func layOut(_ text: String, at origin: CGPoint, font: CTFont, color: CGColor?) -> [TextLine] {
        let ascent = CTFontGetAscent(font)
        let lineHeight = ascent + CTFontGetDescent(font) + CTFontGetLeading(font)
        var attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        if let color {
            attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.enumerated().map { index, line in
            let string = NSAttributedString(string: String(line), attributes: attributes)
            return TextLine(
                line: CTLineCreateWithAttributedString(string as CFAttributedString),
                origin: CGPoint(x: origin.x, y: origin.y - ascent - CGFloat(index) * lineHeight))
        }
    }

    private static func font(size: CGFloat) -> CTFont {
        fonts[size] ?? semiboldSystemFont(size: size)
    }

    private static func semiboldSystemFont(size: CGFloat) -> CTFont {
        let system = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let traits: [String: Any] = [kCTFontWeightTrait as String: 0.3]
        let attributes: [String: Any] = [kCTFontTraitsAttribute as String: traits]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), attributes as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    private static func drawArrow(from: CGPoint, to: CGPoint, width: CGFloat, in context: CGContext) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }
        let ux = dx / length
        let uy = dy / length
        let headLength = min(length, max(12, 4.5 * width))
        let halfWidth = headLength * CGFloat(tan(arrowHalfAngle))
        let base = CGPoint(x: to.x - ux * headLength, y: to.y - uy * headLength)

        if headLength < length {
            context.move(to: from)
            context.addLine(to: base)
            context.strokePath()
        }
        context.move(to: to)
        context.addLine(to: CGPoint(x: base.x - uy * halfWidth, y: base.y + ux * halfWidth))
        context.addLine(to: CGPoint(x: base.x + uy * halfWidth, y: base.y - ux * halfWidth))
        context.closePath()
        context.fillPath()
    }
}
