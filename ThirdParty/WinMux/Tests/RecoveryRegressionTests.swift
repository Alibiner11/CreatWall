import AppKit
import Foundation
import Testing
@testable import AppBundle

struct RecoveryRegressionTests {
    @Test func recoveryPreservesVisibleSpanningOversizedAndPartlyOffscreenFrames() {
        let displays = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: -200, width: 1920, height: 1080)]
        for original in [CGRect(x: 1300, y: 50, width: 800, height: 600),
                         CGRect(x: -200, y: 40, width: 800, height: 600),
                         CGRect(x: 20, y: 20, width: 2500, height: 1200)] {
            #expect(embeddedRecoveryRect(original, displays: displays) == original)
        }
        let disconnected = CGRect(x: -4000, y: -2000, width: 1800, height: 1000)
        let recovered = embeddedRecoveryRect(disconnected, displays: displays)
        #expect(recovered.origin == .zero)
        #expect(recovered.size == disconnected.size)
        #expect(embeddedRecoveryRect(disconnected, displays: []) == disconnected)
    }

    @Test func fixedSizeWindowRestoresPositionWithoutUnnecessarySizeWrite() {
        let target = CGRect(x: 100, y: 100, width: 300, height: 200)
        var actual = CGRect(x: -8000, y: 100, width: 300, height: 200)
        var sizeWrites = 0
        let restored = restoreEmbeddedFrame(target, read: { actual }, setSize: { _ in
            sizeWrites += 1 // This app rejects resizing; its size already matches.
        }, setPosition: { actual.origin = $0 })
        #expect(restored)
        #expect(sizeWrites == 0)
        #expect(actual == target)
    }

    @Test func rejectedFrameDoesNotCountAsRestoredAndMonitorClampingIsReasserted() {
        let target = CGRect(x: 100, y: 100, width: 300, height: 200)
        let rejected = restoreEmbeddedFrame(target, read: { CGRect(x: -8000, y: 100, width: 100, height: 100) },
                                            setSize: { _ in }, setPosition: { _ in })
        #expect(!rejected)
        var actual = CGRect(x: -8000, y: 100, width: 100, height: 100)
        var writes = 0
        let restored = restoreEmbeddedFrame(target, read: { actual }, setSize: {
            writes += 1; actual.size = $0
        }, setPosition: {
            actual.origin = $0
            actual.size = CGSize(width: 200, height: 150) // App constrains on crossing displays.
        })
        #expect(restored && writes == 2 && actual == target)
    }

    @Test func appRejectingResizePastScreenEdgeRecoversOriginalSizeInsideDisplay() {
        let display = CGRect(x: 0, y: 38, width: 1710, height: 1074)
        let target = CGRect(x: 63, y: 107, width: 1679, height: 992)
        var actual = CGRect(x: 63, y: 107, width: 1647, height: 992)
        let restored = restoreEmbeddedFrame(target, read: { actual }, setSize: { size in
            actual.size = CGSize(width: min(size.width, display.maxX - actual.minX), height: size.height)
        }, setPosition: { actual.origin = $0 }, displays: [display])
        #expect(restored)
        #expect(actual == CGRect(x: 31, y: 107, width: 1679, height: 992))
    }

    @Test func concurrentCancellationIsMonotonicAndIdempotent() {
        let job = RunLoopJob()
        #expect(!job.isCancelled)
        DispatchQueue.concurrentPerform(iterations: 10000) { i in
            if i.isMultiple(of: 3) { job.cancel() }
            if job.isCancelled { #expect(job.isCancelled) }
        }
        #expect(job.isCancelled)
        #expect(throws: CancellationError.self) { try job.checkCancellation() }
    }
}
