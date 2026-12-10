import AppKit
import SwiftUI
import Testing
import MASShortcut
@testable import AppBundle

@Suite(.serialized) @MainActor
struct SidebarRenderingTests {
    @Test func monitorScopeEntryIsAvailableForMultipleDisplaysOrFocusedFilter() {
        var snapshot = WorkspaceSidebarSnapshot.empty
        #expect(!WorkspaceSidebarView(snapshot: snapshot).showsMonitorScopeSelector)
        snapshot.configuration.showMonitorSelector = true
        #expect(WorkspaceSidebarView(snapshot: snapshot).showsMonitorScopeSelector)
        snapshot.configuration.showMonitorSelector = false
        snapshot.monitorScopes = [.init(id: workspaceSidebarFocusedScopeId, displayName: "Focused",
            subtitle: nil, systemImageName: "scope", isFocusedMonitor: true)]
        #expect(WorkspaceSidebarView(snapshot: snapshot).showsMonitorScopeSelector)
    }

    @Test func projectHeaderAndFooterRenderSingleAndRenamedProjects() throws {
        _ = NSApplication.shared
        var layout = WorkspaceSidebarConfiguration.empty
        layout.collapsedWidth = 48
        layout.expandedWidth = 240
        for (index, names) in [["默认"], ["我的项目", "另一个项目"], ["我的项目", "另一个项目"], ["我的项目", "另一个项目"]].enumerated() {
            let activeId: WorkspaceProjectId = index >= 2 ? "other" : "default"
            let projects = names.enumerated().map {
                WorkspaceSidebarProjectViewModel(id: $0.offset == 0 ? "default" : "other", displayName: $0.element, colorHex: nil)
            }
            let header = WorkspaceSidebarProjectHeader(
                projects: projects, activeProjectId: activeId, expansionProgress: 1, sectionWidth: 216
            )
            let footer = WorkspaceSidebarProjectPager(
                projects: projects, selectedProjectId: activeId, expansionProgress: 1,
                layout: layout, isProjectMenuOpen: .constant(index == 3),
                renamingProjectId: .constant(nil), renamingProjectText: .constant(""),
                onSelectProject: { _ in }, onCreateProject: {}, onBeginRenameProject: { _ in },
                onCommitRenameProject: {}, onCancelRenameProject: {}, onSetProjectColor: { _, _ in }, onDeleteProject: { _ in }
            )
            let host = NSHostingView(rootView: VStack(alignment: .leading, spacing: 40) {
                header
                footer
            }.padding(12).frame(width: 240, height: 320, alignment: .topLeading).background(Color.black))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 320), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "/tmp/creatwall-sidebar-labels-\(index).png"))
            window.contentView = nil
            window.close()
        }
    }

    @Test func shortcutRightEdgeRecordsInsteadOfClearing() throws {
        _ = NSApplication.shared
        let recorder = RecordingAwareShortcutView(frame: NSRect(x: 0, y: 0, width: 140, height: 28))
        recorder.style = .flat
        recorder.shortcutValue = MASShortcut(keyCode: 20, modifierFlags: [.control, .option])
        let original = recorder.shortcutValue
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 135, y: 14),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        recorder.mouseDown(with: event)
        #expect(recorder.isRecording)
        #expect(recorder.shortcutValue == original)
        recorder.isRecording = false
    }

    @Test func renameWaitsForInputMethodCompositionAndCommitsOnce() {
        var text = "Original"
        var commits = 0
        var cancellations = 0
        let coordinator = WorkspaceSidebarProjectRenameTextField.Coordinator(
            text: Binding(get: { text }, set: { text = $0 }),
            onCommit: { commits += 1 }, onCancel: { cancellations += 1 }, onPanelReady: { _ in }
        )
        let field = NSTextField(string: text)
        let editor = NSTextView()
        editor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        #expect(!coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(!coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(commits == 0 && cancellations == 0 && text == "Original")
        editor.insertText("中文项目", replacementRange: editor.markedRange())
        editor.unmarkText()
        #expect(coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        #expect(commits == 1 && cancellations == 0 && text == "中文项目")
    }

    @Test func projectPagerRendersBothScrollDirections() throws {
        _ = NSApplication.shared
        let projects = [
            WorkspaceSidebarProjectViewModel(id: "default", displayName: "Default", colorHex: nil),
            WorkspaceSidebarProjectViewModel(id: "test", displayName: "Test", colorHex: "#778899"),
        ]
        var layout = WorkspaceSidebarConfiguration.empty
        layout.collapsedWidth = 48
        layout.expandedWidth = 240
        for progress: CGFloat in [0, 1] {
            let pager = WorkspaceSidebarProjectPager(
                projects: projects, selectedProjectId: "default", expansionProgress: progress,
                layout: layout, isProjectMenuOpen: .constant(false),
                renamingProjectId: .constant(nil), renamingProjectText: .constant(""),
                onSelectProject: { _ in }, onCreateProject: {}, onBeginRenameProject: { _ in },
                onCommitRenameProject: {}, onCancelRenameProject: {},
                onSetProjectColor: { _, _ in }, onDeleteProject: { _ in }
            )
            let host = NSHostingView(rootView: pager)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 160),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            #expect(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0)
            window.contentView = nil
            window.close()
        }
    }
}

extension SidebarRenderingTests {
    @Test func parallelBrowseSurvivesActiveProjectSwitchAndSwapsDistinctColumns() {
        let ids: [WorkspaceProjectId] = ["default", "second", "third"]
        let split = WorkspaceSidebarBrowseMode.split(otherProjectId: "second")
        #expect(split.changingActiveProject(from: "default", to: "second", available: ids) == .split(otherProjectId: "default"))
        #expect(split.changingActiveProject(from: "default", to: "third", available: ids) == split)
        #expect(split.changingActiveProject(from: "default", to: "default", available: ids) == split)
        #expect(split.changingActiveProject(from: "default", to: "third", available: ["default", "third"]) == .activeProject)
        #expect(split.changingActiveProject(from: "default", to: "second", available: ["second"]) == .activeProject)
        #expect(WorkspaceSidebarBrowseMode.activeProject.changingActiveProject(from: "default", to: "second", available: ids) == .activeProject)
    }

    @Test func parallelHeaderFooterAndWorkspacesFitExpandedSidebar() throws {
        _ = NSApplication.shared
        var snapshot = WorkspaceSidebarSnapshot.empty
        snapshot.configuration.collapsedWidth = 48
        snapshot.configuration.expandedWidth = 240
        snapshot.visibleWidth = 480
        snapshot.projects = [
            .init(id: "default", displayName: "默认", colorHex: nil),
            .init(id: "second", displayName: "另一个项目", colorHex: nil),
            .init(id: "third", displayName: "第三个项目", colorHex: nil),
        ]
        snapshot.workspaces = snapshot.projects.enumerated().map { index, project in
            WorkspaceSidebarWorkspaceViewModel(name: "workspace-\(index)", projectId: project.id,
                displayName: "Workspace \(index + 1)", sidebarLabel: "Workspace \(index + 1)", isGeneratedName: false,
                monitorScopeId: "test", monitorName: nil, isFocused: index == 0, isVisible: index == 0, items: [])
        }
        let sidebar = WorkspaceSidebarView(snapshot: snapshot)
        let width = sidebar.workspaceSidebarSplitSectionWidth(expansionProgress: 1)
        #expect(width + workspaceSidebarContentLeadingInset + workspaceSidebarContentTrailingInset == 480)
        let header = WorkspaceSidebarProjectHeader(projects: snapshot.projects, activeProjectId: "default",
            expansionProgress: 1, sectionWidth: width, browsedProjectId: "second")
        let footer = WorkspaceSidebarProjectPager(projects: snapshot.projects, selectedProjectId: "default",
            expansionProgress: 1, layout: snapshot.configuration, expandedSectionWidth: width,
            isProjectMenuOpen: .constant(false), renamingProjectId: .constant(nil), renamingProjectText: .constant(""),
            onSelectProject: { _ in }, onCreateProject: {}, onBeginRenameProject: { _ in }, onCommitRenameProject: {},
            onCancelRenameProject: {}, onSetProjectColor: { _, _ in }, onDeleteProject: { _ in })
        #expect(footer.sectionWidth == width)
        #expect(footer.projectMenuWidth < 160)
        let grouped = Dictionary(grouping: snapshot.workspaces, by: \.projectId)
        let host = NSHostingView(rootView: VStack(alignment: .leading, spacing: 12) {
            header
            sidebar.splitWorkspacePage(activeProjectId: "default", browsedProjectId: "second", expansionProgress: 1,
                leadingInset: 0, trailingInset: 0, topPadding: 0, visibleWorkspacesByProject: grouped)
            footer
        }.padding(12).frame(width: 480, height: 600).background(Color.black).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/creatwall-sidebar-parallel.png"))
    }
}
