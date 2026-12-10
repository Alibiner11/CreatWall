import MASShortcut
import SwiftUI

public struct ShortcutRecorderView: NSViewRepresentable {
    @Binding var shortcut: MASShortcut?
    var onChange: (MASShortcut?) -> Void
    var onRecordingChanged: (Bool) -> Void
    var style: MASShortcutViewStyle

    public init(shortcut: Binding<MASShortcut?>, onChange: @escaping (MASShortcut?) -> Void,
                onRecordingChanged: @escaping (Bool) -> Void = { _ in }, style: MASShortcutViewStyle = .default) {
        _shortcut = shortcut
        self.onChange = onChange
        self.onRecordingChanged = onRecordingChanged
        self.style = style
    }

    public final class Coordinator {
        let recordingID = UUID()
        var recordingEnded: () -> Void = {}
        var isSynchronizingShortcut = false
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> RecordingAwareShortcutView {
        let recorder = RecordingAwareShortcutView(frame: .zero)
        context.coordinator.recordingEnded = { onRecordingChanged(false) }
        recorder.style = style
        recorder.shortcutValidator = nil
        recorder.onRecordingChanged = { isRecording in
            Task { @MainActor in
                WinMuxHostSettings.setRecording(isRecording, id: context.coordinator.recordingID)
                onRecordingChanged(isRecording)
            }
        }
        recorder.shortcutValueChange = { sender in
            let newValue = sender.shortcutValue
            guard !context.coordinator.isSynchronizingShortcut else { return }
            shortcut = newValue
            onChange(newValue)
        }
        return recorder
    }

    public func updateNSView(_ nsView: RecordingAwareShortcutView, context: Context) {
        guard !nsView.isRecording else { return }
        let shouldUpdate: Bool
        if let shortcut, let existing = nsView.shortcutValue {
            shouldUpdate = !existing.isEqual(shortcut)
        } else {
            shouldUpdate = (shortcut != nil) || (nsView.shortcutValue != nil)
        }
        if shouldUpdate {
            context.coordinator.isSynchronizingShortcut = true
            defer { context.coordinator.isSynchronizingShortcut = false }
            nsView.shortcutValue = shortcut
        }
    }

    public static func dismantleNSView(_ nsView: RecordingAwareShortcutView, coordinator: Coordinator) {
        nsView.shortcutValueChange = nil
        nsView.onRecordingChanged = { _ in }
        coordinator.recordingEnded()
        Task { @MainActor in
            WinMuxHostSettings.setRecording(false, id: coordinator.recordingID)
        }
    }
}

public final class RecordingAwareShortcutView: MASShortcutView {
    var onRecordingChanged: (Bool) -> Void = { _ in }

    public override func draw(_ dirtyRect: NSRect) {
        guard style == .flat else { super.draw(dirtyRect); return }
        let title = isRecording ? WM("按下快捷键…") : (shortcutValue?.description ?? WM("侧栏快捷键"))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
        let size = text.size()
        text.draw(in: NSRect(x: 8, y: (bounds.height - size.height) / 2, width: max(0, bounds.width - 16), height: size.height))
    }

    public override func mouseDown(with event: NSEvent) {
        guard style == .flat else { super.mouseDown(with: event); return }
        // The whole control edits the shortcut; there is no hidden delete region.
        if isEnabled { isRecording.toggle() }
    }

    public override func updateTrackingAreas() {
        guard style == .flat else { super.updateTrackingAreas(); return }
        trackingAreas.forEach { removeTrackingArea($0) }
        removeAllToolTips()
    }

    public override func accessibilityHelp() -> String? {
        style == .flat ? WM("点击录入快捷键。") : super.accessibilityHelp()
    }

    public override var isRecording: Bool {
        didSet {
            guard oldValue != isRecording else { return }
            onRecordingChanged(isRecording)
        }
    }
}
