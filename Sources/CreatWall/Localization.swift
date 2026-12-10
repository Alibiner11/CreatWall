import AppBundle
import Foundation
import Observation
import SwiftUI

extension Notification.Name {
  static let appLanguageDidChange = Notification.Name("CreatWall.AppLanguageDidChange")
}

@Observable
final class AppLanguagePreferences {
  private(set) var selection =
    UserDefaults.standard.string(forKey: EmbeddedLocalization.preferenceKey) ?? ""

  @MainActor
  func select(_ language: String) {
    guard language.isEmpty || Localization.languages.contains(language), selection != language else {
      return
    }
    if language.isEmpty {
      UserDefaults.standard.removeObject(forKey: EmbeddedLocalization.preferenceKey)
    } else {
      UserDefaults.standard.set(language, forKey: EmbeddedLocalization.preferenceKey)
    }
    selection = language
    NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
    EmbeddedLocalization.refreshInterface()
  }
}

/// AppKit and SwiftUI share the same native .lproj resources, including in the app bundle.
enum Localization {
  static let preferences = AppLanguagePreferences()
  static let languages = [
    "zh-Hans", "zh-Hant", "en", "ja", "ko", "fr", "de", "es", "pt", "ru", "ar", "hi",
  ]
  static let languageNames = [
    "zh-Hans": "简体中文", "zh-Hant": "繁體中文", "en": "English", "ja": "日本語",
    "ko": "한국어", "fr": "Français", "de": "Deutsch", "es": "Español",
    "pt": "Português", "ru": "Русский", "ar": "العربية", "hi": "हिन्दी",
  ]
  static var language: String {
    let preferred = preferences.selection
    if languages.contains(preferred) { return preferred }
    return Bundle.preferredLocalizations(from: languages, forPreferences: Locale.preferredLanguages).first
      ?? "en"
  }
  static var locale: Locale {
    Locale(identifier: language + "_" + (Locale.current.region?.identifier ?? "US"))
  }
  static var calendar: Calendar {
    var calendar = Calendar.current
    calendar.locale = locale
    return calendar
  }
  static var isRTL: Bool { language == "ar" }
  static let bundle: Bundle = {
    if let resource = Bundle.main.resourceURL?.appendingPathComponent("CreatWall_CreatWall.bundle"),
      let bundle = Bundle(url: resource)
    {
      return bundle
    }
    #if SWIFT_PACKAGE
    return Bundle.module
    #else
    return Bundle.main
    #endif
  }()
  private static let languageBundles = Dictionary(uniqueKeysWithValues: languages.compactMap { code in
    bundle.url(forResource: code, withExtension: "lproj")
      .flatMap(Bundle.init(url:)).map { (code, $0) }
  })
  static var stringsBundle: Bundle { languageBundles[language] ?? bundle }
  static func argument(_ value: Any) -> String {
    if let n = value as? Int { return n.formatted(.number.locale(locale)) }
    if let n = value as? Double {
      return n.formatted(.number.locale(locale).precision(.fractionLength(0...2)))
    }
    return String(describing: value)
  }
}
func L(_ key: String, _ arguments: Any...) -> String {
  let template = Localization.stringsBundle.localizedString(forKey: key, value: nil, table: nil)
  guard !arguments.isEmpty else { return template }
  // Build from the original template so user text containing a token is not substituted again.
  let regex = try! NSRegularExpression(pattern: #"\{([0-9]+)\}"#)
  let value = NSMutableString(string: template)
  for match in regex.matches(
    in: template, range: NSRange(location: 0, length: (template as NSString).length)
  ).reversed() {
    let index = Int((template as NSString).substring(with: match.range(at: 1)))!
    if index < arguments.count {
      value.replaceCharacters(in: match.range, with: Localization.argument(arguments[index]))
    }
  }
  return value as String
}
extension View {
  func appLanguage() -> some View {
    modifier(AppLanguageModifier())
  }
}

private struct AppLanguageModifier: ViewModifier {
  func body(content: Content) -> some View {
    content.environment(\.layoutDirection, Localization.isRTL ? .rightToLeft : .leftToRight)
      .environment(\.locale, Localization.locale)
  }
}

extension Date {
  func appCalendarDate(locale: Locale = Localization.locale) -> String {
    guard locale.language.languageCode?.identifier == "zh" else {
      return formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.dateFormat = "yyyy年MM月dd日"
    return formatter.string(from: self)
  }
  func appFormatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
    formatted(Date.FormatStyle(date: date, time: time, locale: Localization.locale))
  }
}
