import CoreGraphics
import Foundation

/// Reads the `d` attribute of an SVG path (all commands, absolute and relative, arcs included) into a `CGPath`.
/// Used for the store logos, which are drawn as shapes so they stay sharp at any size.
public enum SVGPath {
    public static func parse(_ d: String) -> CGPath? {
        var scanner = Tokens(d)
        let path = CGMutablePath()
        var current = CGPoint.zero, start = CGPoint.zero
        var lastControl: CGPoint?
        var lastCommand: Character = " "
        var command: Character?

        while let next = scanner.command(after: command) {
            let c = next
            let relative = c.isLowercase
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y) }
            switch c.uppercased().first! {
            case "M":
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                current = point(x, y); start = current
                path.move(to: current)
                // Further pairs after a move are lines.
                command = relative ? "l" : "L"
                lastControl = nil; lastCommand = "M"
                continue
            case "L":
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                current = point(x, y); path.addLine(to: current); lastControl = nil
            case "H":
                guard let x = scanner.number() else { return nil }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y); path.addLine(to: current); lastControl = nil
            case "V":
                guard let y = scanner.number() else { return nil }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y); path.addLine(to: current); lastControl = nil
            case "C":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return nil }
                let c1 = point(x1, y1), c2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end; lastControl = c2
            case "S":
                guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return nil }
                let c1 = "CS".contains(lastCommand) ? reflect(lastControl, around: current) : current
                let c2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end; lastControl = c2
            case "Q":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return nil }
                let control = point(x1, y1), end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                current = end; lastControl = control
            case "T":
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                let control = "QT".contains(lastCommand) ? reflect(lastControl, around: current) : current
                let end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                current = end; lastControl = control
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return nil }
                let end = point(x, y)
                addArc(to: path, from: current, to: end, rx: abs(rx), ry: abs(ry), rotation: rotation, large: large, sweep: sweep)
                current = end; lastControl = nil
            case "Z":
                path.closeSubpath()
                current = start; lastControl = nil
                lastCommand = "Z"
                command = nil
                continue
            default:
                return nil
            }
            lastCommand = Character(c.uppercased())
            command = c
        }
        return path
    }

    private static func reflect(_ point: CGPoint?, around center: CGPoint) -> CGPoint {
        guard let point else { return center }
        return CGPoint(x: 2 * center.x - point.x, y: 2 * center.y - point.y)
    }

    /// An elliptical arc as cubic curves (SVG 1.1, appendix F.6).
    private static func addArc(to path: CGMutablePath, from p1: CGPoint, to p2: CGPoint, rx: CGFloat, ry: CGFloat,
                               rotation: CGFloat, large: Bool, sweep: Bool) {
        guard rx > 0, ry > 0, p1 != p2 else { path.addLine(to: p2); return }
        var rx = rx, ry = ry
        let phi = rotation * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = sqrt(max(0, numerator / denominator))
        if large == sweep { factor = -factor }
        let cx1 = factor * rx * y1 / ry, cy1 = -factor * ry * x1 / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (p1.x + p2.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (p1.y + p2.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let sign: CGFloat = ux * vy - uy * vx < 0 ? -1 : 1
            let dot = (ux * vx + uy * vy) / (sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy))
            return sign * acos(min(1, max(-1, dot)))
        }
        let theta1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi } else if sweep && delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let step = delta / CGFloat(segments)
        let k = 4 / 3 * tan(step / 4)
        func onEllipse(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi, y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi)
        }
        func derivative(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cosPhi - ry * cos(t) * sinPhi, y: -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi)
        }
        var t = theta1
        for _ in 0..<segments {
            let a = onEllipse(t), b = onEllipse(t + step), da = derivative(t), db = derivative(t + step)
            path.addCurve(to: b, control1: CGPoint(x: a.x + k * da.x, y: a.y + k * da.y),
                          control2: CGPoint(x: b.x - k * db.x, y: b.y - k * db.y))
            t += step
        }
    }

    /// Numbers in path data may run together ("1.5-.3", ".5.5"), and arc flags may be a single digit with no separator.
    private struct Tokens {
        let chars: [Character]
        var index = 0
        init(_ text: String) { chars = Array(text) }

        mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == "," || chars[index].isNewline || chars[index] == "\t" { index += 1 }
        }

        /// The next command letter, or a repeat of `previous` when more numbers follow it.
        mutating func command(after previous: Character?) -> Character? {
            skipSeparators()
            guard index < chars.count else { return nil }
            if chars[index].isLetter { defer { index += 1 }; return chars[index] }
            return previous
        }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < chars.count, chars[index] == "0" || chars[index] == "1" else { return nil }
            defer { index += 1 }
            return chars[index] == "1"
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let begin = index
            if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
            var seenDot = false, seenDigit = false
            while index < chars.count {
                let ch = chars[index]
                if ch.isNumber { seenDigit = true; index += 1 }
                else if ch == ".", !seenDot { seenDot = true; index += 1 }
                else if ch == "e" || ch == "E", seenDigit {
                    index += 1
                    if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
                } else { break }
            }
            guard seenDigit, let value = Double(String(chars[begin..<index])) else { index = begin; return nil }
            return CGFloat(value)
        }
    }
}
