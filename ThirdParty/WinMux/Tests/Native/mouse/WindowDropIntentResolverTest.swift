@testable import AppBundle
import XCTest

final class WindowDropIntentResolverTest: XCTestCase {
    func testResolvesTopBandAsTabZone() {
        let resolution = resolve(point: CGPoint(x: 150, y: 115))
        XCTAssertEqual(resolution?.intent.zone, .tab)
        XCTAssertEqual(resolution?.intent.sourceWindowId, 1)
        XCTAssertEqual(resolution?.intent.targetWindowId, 2)
    }

    func testResolvesBodyZones() {
        XCTAssertEqual(resolve(point: CGPoint(x: 110, y: 210))?.intent.zone, .left)
        XCTAssertEqual(resolve(point: CGPoint(x: 290, y: 210))?.intent.zone, .right)
        XCTAssertEqual(resolve(point: CGPoint(x: 200, y: 160))?.intent.zone, .top)
        XCTAssertEqual(resolve(point: CGPoint(x: 200, y: 210))?.intent.zone, .middle)
        XCTAssertEqual(resolve(point: CGPoint(x: 200, y: 285))?.intent.zone, .bottom)
    }

    func testWithoutTabZoneTheEntireOriginalTopBandAcceptsDirectionalDrops() {
        let targets: [(CGPoint, WindowDropZone)] = [
            (CGPoint(x: 110, y: 115), .top),
            (CGPoint(x: 110, y: 210), .left),
            (CGPoint(x: 200, y: 115), .top),
            (CGPoint(x: 290, y: 115), .top),
            (CGPoint(x: 290, y: 210), .right),
            (CGPoint(x: 290, y: 300), .bottom),
            (CGPoint(x: 200, y: 210), .middle),
            (CGPoint(x: 200, y: 300), .bottom),
        ]
        for (point, expectedZone) in targets {
            let resolution = resolve(point: point, includesTabZone: false)
            XCTAssertEqual(resolution?.intent.zone, expectedZone)
            XCTAssertEqual(resolution?.zones.map(\.zone), [.top, .bottom, .left, .right, .middle])
        }
    }

    func testEmbeddedPanelHasOnlyFourDirectionsAndSwap() throws {
        let frame = Rect(topLeftX: -1040, topLeftY: 31, width: 901, height: 605)
        let resolver = WindowDropIntentResolver(includesTabZone: false)
        let zones = WindowIntentZoneBuilder.zones(in: frame, includesTabZone: false)
        XCTAssertEqual(zones.count, 5)
        for cell in zones {
            let result = try XCTUnwrap(resolver.resolve(sourceWindowId: 1, targetWindowId: 2,
                                                        pointer: cell.frame.center, targetFrame: frame))
            XCTAssertEqual(result.intent.zone, cell.zone)
            XCTAssertEqual(windowDropIntentActivePreviewRect(for: result), cell.frame)
            if let position = cell.zone.stackSplitPosition {
                let (source, remaining) = frame.splitFrames(position: position)
                XCTAssertEqual(source.area + remaining.area, frame.area)
                XCTAssertEqual(source.intersection(remaining).area, 0)
            }
        }
    }

    func testActivePreviewRectUsesActiveZoneFrame() {
        let resolution = resolve(point: CGPoint(x: 200, y: 210)).orDie()
        assertRect(windowDropIntentActivePreviewRect(for: resolution), x: 170, y: 195.2, width: 70, height: 57.4)
    }

    func testRejectsSourceAsTargetAndOutsidePointer() {
        let frame = Rect(topLeftX: 100, topLeftY: 100, width: 210, height: 210)
        XCTAssertNil(WindowDropIntentResolver().resolve(
            sourceWindowId: 1,
            targetWindowId: 1,
            pointer: CGPoint(x: 150, y: 150),
            targetFrame: frame,
        ))
        XCTAssertNil(WindowDropIntentResolver().resolve(
            sourceWindowId: 1,
            targetWindowId: 2,
            pointer: CGPoint(x: 99, y: 150),
            targetFrame: frame,
        ))
    }

    private func resolve(point: CGPoint, includesTabZone: Bool = true) -> WindowDropIntentResolution? {
        WindowDropIntentResolver(includesTabZone: includesTabZone).resolve(
            sourceWindowId: 1,
            targetWindowId: 2,
            pointer: point,
            targetFrame: Rect(topLeftX: 100, topLeftY: 100, width: 210, height: 210),
        )
    }

    private func assertRect(
        _ rect: Rect?,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let rect else {
            XCTFail("Expected rect", file: file, line: line)
            return
        }
        XCTAssertEqual(rect.topLeftX, x, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(rect.topLeftY, y, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: 0.0001, file: file, line: line)
    }
}
