import CoreGraphics
import Testing
@testable import AlloyCore

struct SVGPathTests {
    @Test func circleFromTwoArcsFillsItsBox() throws {
        let path = try #require(SVGPath.parse("M0 12a12 12 0 1 0 24 0a12 12 0 1 0-24 0z"))
        let box = path.boundingBoxOfPath
        #expect(abs(box.minX) < 0.01 && abs(box.minY) < 0.01)
        #expect(abs(box.width - 24) < 0.01 && abs(box.height - 24) < 0.01)
    }

    @Test func numbersAndFlagsWithoutSeparators() throws {
        // "01" is two flags, and "-.5" starts a new number.
        let path = try #require(SVGPath.parse("M2 2a1 1 0 01-1 1h-.5.5v.25z"))
        #expect(path.currentPoint == CGPoint(x: 2, y: 2))
        #expect(!path.isEmpty)
    }

    @Test func relativeAndSmoothCurves() throws {
        let path = try #require(SVGPath.parse("M1 1c1 0 2 1 2 2s1 2 2 2l1 1H10V10z"))
        let box = path.boundingBoxOfPath
        #expect(box.maxX == 10 && box.maxY == 10)
    }

    @Test func rejectsGarbage() {
        #expect(SVGPath.parse("M1 1 X 2") == nil)
    }
}
