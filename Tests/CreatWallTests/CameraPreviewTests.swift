import AppKit
import AVFoundation
import Testing
@testable import CreatWall

@Test @MainActor func cameraPreviewClipsAllFourCorners() throws {
  let width = 104
  let height = 96
  let surface = CameraSurface(frame: NSRect(x: 0, y: 0, width: width, height: height))
  let preview = AVCaptureVideoPreviewLayer(session: AVCaptureSession())
  preview.backgroundColor = NSColor.white.cgColor
  surface.attach(preview, cornerRadius: 8)
  surface.layout()

  let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
  let layer = try #require(surface.layer)
  layer.render(in: bitmap)
  let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
  func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4 + 3] }
  #expect(alpha(width / 2, height / 2) == 255)
  #expect(alpha(0, 0) == 0)
  #expect(alpha(width - 1, 0) == 0)
  #expect(alpha(0, height - 1) == 0)
  #expect(alpha(width - 1, height - 1) == 0)
}

@Test @MainActor func cameraPreviewSurvivesSurfaceReplacementAndLateCleanup() throws {
  let camera = Camera()
  let preview = camera.previewLayer
  let first = CameraSurface(frame: NSRect(x: 0, y: 0, width: 120, height: 112))
  first.attach(preview, cornerRadius: 8)
  first.layout()
  #expect(preview.session === camera.session)
  #expect(preview.frame == first.bounds)
  var previous = first
  for _ in 0..<5 {
    let replacement = CameraSurface(frame: first.frame)
    replacement.attach(camera.previewLayer, cornerRadius: 8)
    replacement.layout()
    // SwiftUI can retain the removed view until after the next mirror opens.
    previous.detach()
    #expect(camera.previewLayer === preview)
    #expect(preview.superlayer === replacement.layer)
    #expect(preview.superlayer?.cornerRadius == 8 && preview.superlayer?.masksToBounds == true)
    #expect(preview.session === camera.session)
    #expect(previous.preview == nil)
    previous = replacement
  }
  previous.detach()
  #expect(preview.superlayer == nil)
  previous.attach(preview, cornerRadius: 8)
  previous.layout()
  #expect(preview.superlayer === previous.layer)
  #expect(preview.frame == previous.bounds)
}
