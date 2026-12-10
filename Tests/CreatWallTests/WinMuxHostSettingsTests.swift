import AppKit
import Foundation
import MASShortcut
import Testing
@testable import AppBundle
@testable import CreatWall

@Suite(.serialized) @MainActor
struct WinMuxHostSettingsTests {
  @Test func loginRequestUsesHostAndPropagatesFailure() throws {
    let previous = WinMuxHostSettings.setStartAtLogin
    defer { WinMuxHostSettings.setStartAtLogin = previous }
    var requests: [Bool] = []
    WinMuxHostSettings.setStartAtLogin = { enabled in
      requests.append(enabled)
      if enabled { throw CocoaError(.featureUnsupported) }
    }
    #expect(throws: CocoaError.self) { try WinMuxHostSettings.applyStartAtLogin(true) }
    try WinMuxHostSettings.applyStartAtLogin(false)
    #expect(requests == [true, false])
  }

  @Test func loginRequestWithoutHostHandlerDoesNotReportSuccess() {
    let previous = WinMuxHostSettings.setStartAtLogin
    defer { WinMuxHostSettings.setStartAtLogin = previous }
    WinMuxHostSettings.setStartAtLogin = nil
    #expect(throws: (any Error).self) { try WinMuxHostSettings.applyStartAtLogin(true) }
  }

  @Test func dismantlingAnIdleRecorderDoesNotResumeAnotherRecorder() {
    let previous = WinMuxHostSettings.recordingChanged
    defer { WinMuxHostSettings.recordingChanged = previous }
    var transitions: [Bool] = []
    WinMuxHostSettings.recordingChanged = { transitions.append($0) }
    let active = UUID(), other = UUID()
    WinMuxHostSettings.setRecording(true, id: active)
    #expect(WinMuxHostSettings.isRecording)
    WinMuxHostSettings.setRecording(false, id: other)
    #expect(transitions == [true])
    WinMuxHostSettings.setRecording(true, id: other)
    WinMuxHostSettings.setRecording(false, id: active)
    #expect(transitions == [true])
    WinMuxHostSettings.setRecording(false, id: other)
    #expect(transitions == [true, false])
    #expect(!WinMuxHostSettings.isRecording)
  }

  @Test func existingConfigErrorIsRetainedWithoutChangingWorkbenchPage() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let previous = MessageModel.shared.message
    defer { MessageModel.shared.message = previous }
    MessageModel.shared.message = Message(description: "Config error", body: "Existing error")
    let store = Store(directory: directory)
    let feature = WindowManagementFeature(store: store)
    #expect(feature.error == "Config error\nExisting error")
    #expect(store.page == .home)
    #expect(!feature.showAccessibilityPrompt)
  }

  @Test func hotkeyResetRetainsActiveRecorderSuspension() {
    let recorder = UUID()
    defer { WinMuxHostSettings.setRecording(false, id: recorder) }
    WinMuxHostSettings.setRecording(true, id: recorder)
    resetHotKeys()
    #expect(WinMuxHostSettings.isRecording)
    #expect(hotkeysAreSuspended)
  }

  @Test func backgroundConfigErrorsRemainVisibleWithoutOpeningWorkbench() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let previous = MessageModel.shared.message
    defer { MessageModel.shared.message = previous }
    MessageModel.shared.message = nil
    let store = Store(directory: directory)
    let feature = WindowManagementFeature(store: store)
    MessageModel.shared.message = Message(description: "Config error", body: "Invalid binding")
    #expect(feature.manager.state == .stopped)
    #expect(feature.error == "Config error\nInvalid binding")
    #expect(store.page == .home)
    #expect(!feature.showAccessibilityPrompt)
  }

  @Test func reservedHostShortcutsRejectConfigBeforeActivation() throws {
    let previous = WinMuxHostSettings.shortcutConflict
    defer { WinMuxHostSettings.shortcutConflict = previous }
    WinMuxHostSettings.shortcutConflict = { _ in "Reserved host shortcut" }
    let candidate = parseConfig("""
      [mode.main.binding]
      ctrl-alt-3 = 'workspace 1'
      """)
    #expect(candidate.errors.isEmpty)
    #expect(throws: (any Error).self) {
      try WinMuxHostSettings.validateShortcuts(in: candidate.config)
    }
  }
}
