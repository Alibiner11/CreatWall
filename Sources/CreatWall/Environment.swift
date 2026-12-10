import AVFoundation
import os
import AppKit
import NaturalLanguage
import SwiftUI
import Translation

@MainActor final class AppModel: ObservableObject {
  let store: Store
  let wallpapers: WallpaperService
  let desktopTypography: DesktopTypographyService
  let windowManagement: WindowManagementFeature
  let apps = AppCatalog()
  let metrics = Metrics()
  let tools: IslandTools
  let activities: SystemActivities
  let weather: Weather
  let shortcuts = Shortcuts()
  let focus: FocusClock
  let sync: CalendarSync
  let alerts: Alerts
  var showSettings: (() -> Void)?
  var islandExpanded: ((IslandController) -> Void)?
  var showFullscreen: (() -> Void)?
  var previewIslandWidth: ((Double?) -> Void)?
  init(store: Store? = nil, weather: Weather? = nil) {
    #if DEBUG
      let testDirectory = ProcessInfo.processInfo.environment["CREATWALL_TEST_DATA_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
      self.store = store ?? testDirectory.map { Store(directory: $0) } ?? Store()
      Logger(subsystem: "com.creatwall.desktop", category: "launch").info("debug test data configured=\(testDirectory != nil)")
    #else
      self.store = store ?? Store()
    #endif
    let support = self.store.url.deletingLastPathComponent()
    wallpapers = WallpaperService(directory: support.appendingPathComponent("Wallpapers"))
    desktopTypography = DesktopTypographyService(directory: support.appendingPathComponent("DesktopComponents"))
    windowManagement = WindowManagementFeature(store: self.store)
    self.weather = weather ?? Weather()
    activities = SystemActivities(metrics: metrics, store: self.store)
    focus = FocusClock(store: self.store)
    sync = CalendarSync(store: self.store)
    alerts = Alerts(store: self.store, metrics: metrics)
    alerts.weather = self.weather
    tools = IslandTools(store: self.store)
    activities.attach(tools: tools)
    tools.onFinished = { [weak activities, weak alerts] title in
      activities?.announce(id: "timer-finished", symbol: "bell.fill", title: title)
      alerts?.send(title, "CreatWall")
    }
    self.store.cleanShelf()
    apps.scan()
  }
}
struct TranslationPane: View {
  @State private var input = ""
  @State private var output = ""
  @State private var language = "zh-Hans"
  @State private var sourceLanguage = ""
  @State private var config: TranslationSession.Configuration?
  @State private var busy = false
  @State private var error = ""
  @State private var speech = AVSpeechSynthesizer()
  func speak(_ text: String, language: String? = nil) {
    speech.stopSpeaking(at: .immediate)
    let utterance = AVSpeechUtterance(string: text)
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    utterance.voice = AVSpeechSynthesisVoice(
      language: language ?? recognizer.dominantLanguage?.rawValue)
    speech.speak(utterance)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      GroupCard(L("原文")) {
        AppTextEditor(text: $input).font(.system(size: 14)).scrollContentBackground(.hidden).padding(.vertical, 8).frame(height: 170).background(.white, in: RoundedRectangle(cornerRadius: 10))
      }
      HStack {
          ChoiceMenu(title: L("原文"), selection: $sourceLanguage, options: [("", L("自动检测"))] + Localization.languages.map { ($0, Localization.locale.localizedString(forIdentifier: $0) ?? $0) }).disabled(busy)
          Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(.secondary)
          ChoiceMenu(title: L("译为"), selection: $language, options: Localization.languages.map { ($0, Localization.locale.localizedString(forIdentifier: $0) ?? $0) }).disabled(busy)
        }
      HStack {
          Button(L("朗读")) { speak(input) }.disabled(input.isEmpty)
          Button(L("停止")) { speech.stopSpeaking(at: .immediate) }
          Spacer()
          if busy { ProgressView().controlSize(.small) }
          Button(busy ? L("翻译中…") : L("翻译")) {
            error = ""
            if !sourceLanguage.isEmpty && sourceLanguage == language {
              output = input
              return
            }
            busy = true
            if config != nil {
              config?.invalidate()
            } else {
              config = TranslationSession.Configuration(
                source: sourceLanguage.isEmpty ? nil : Locale.Language(identifier: sourceLanguage),
                target: Locale.Language(identifier: language))
            }
          }.buttonStyle(PillButtonStyle(primary: true)).disabled(
            input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
      }
      GroupCard(L("译文")) {
        if output.isEmpty {
          EmptyContent(
            icon: "character.bubble", title: L("使用系统翻译"), detail: L("首次使用可能需要下载语言资源。原文不发送给第三方翻译服务。")
          )
        } else {
          Text(output).font(.system(size: 14)).textSelection(.enabled).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading).padding(10).background(.white, in: RoundedRectangle(cornerRadius: 10))
          Button(L("朗读译文")) { speak(output, language: language) }
        }
      }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
    }.translationTask(config) { session in
      do { output = try await session.translate(input).targetText } catch {
        self.error = error.localizedDescription
      }
      busy = false
    }.onChange(of: language) { _, _ in config = nil }.onChange(of: sourceLanguage) { _, _ in
      config = nil
    }.onDisappear { speech.stopSpeaking(at: .immediate) }
  }
}
