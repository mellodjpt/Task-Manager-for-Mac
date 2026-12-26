import AppKit

/// Language of the app. The choice is stored where macOS keeps its own per-app language
/// (System Settings › Language & Region › Applications), so both always show the same thing.
enum LanguageChoice: String, CaseIterable, Identifiable {
    case system, en, pt = "pt-PT", fr, es, de, it
    var id: String { rawValue }
    /// Each language in its own language; not translated.
    var title: String {
        switch self {
        case .system: L("System language")
        case .en: "English"
        case .pt: "Português"
        case .fr: "Français"
        case .es: "Español"
        case .de: "Deutsch"
        case .it: "Italiano"
        }
    }

    private static func languages(_ app: CFString) -> [String]? {
        CFPreferencesCopyValue("AppleLanguages" as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
    }

    static func best(_ wanted: [String]) -> String {
        Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: wanted).first ?? "en"
    }

    static var current: LanguageChoice {
        get {
            guard let own = languages(kCFPreferencesCurrentApplication) else { return .system }
            let l = best(own)
            return l.hasPrefix("pt") ? .pt : LanguageChoice(rawValue: l) ?? .en
        }
        set {
            if newValue == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            else { UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages") }
        }
    }

    /// The choice in force since this launch; macOS only reads it when an app starts.
    static let atLaunch = current

    /// Localization that matches the language of macOS, whatever the language of the app.
    static var systemLocalization: String {
        atLaunch == .system ? Bundle.main.preferredLocalizations.first ?? "en" : best(languages(kCFPreferencesAnyApplication) ?? ["en"])
    }
}

/// Name shown by the app. The bundle is never modified, so its signature stays valid.
enum NameChoice: String, CaseIterable, Identifiable {
    case system, language, en, pt = "pt-PT", fr, es, de, it
    static let key = "appName"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: L("System language")
        case .language: L("Same as app language")
        default: name
        }
    }
    var name: String {
        switch self {
        case .system: Self.translated(LanguageChoice.systemLocalization)
        case .language: L("Task Manager")
        default: Self.translated(rawValue)
        }
    }

    static var current: NameChoice { NameChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    private static func translated(_ localization: String) -> String {
        Bundle.main.path(forResource: localization, ofType: "lproj").flatMap(Bundle.init(path:))?
            .localizedString(forKey: "Task Manager", value: nil, table: nil) ?? "Task Manager"
    }

    /// The title of the application menu is drawn by macOS from the name in memory when the app starts.
    @MainActor static func applyAtLaunch() {
        let name = current.name
        // The dictionaries of CFBundle itself: the ones of Bundle are copies in Swift.
        for d in [CFBundleGetLocalInfoDictionary(CFBundleGetMainBundle()), CFBundleGetInfoDictionary(CFBundleGetMainBundle())] {
            if let d = d as AnyObject as? NSMutableDictionary, d["CFBundleName"] != nil { d["CFBundleName"] = name }
        }
        nameAtLaunch = name
    }
    @MainActor private(set) static var nameAtLaunch = ""
}

/// Text that mentions the app: the natural sentence when the name is the one of the current language, or a neutral one.
func N(_ own: String, _ generic: String, _ args: String...) -> String {
    let name = NameChoice.current.name, usual = name == L("Task Manager")
    let format = L(usual ? own : generic), all = usual ? args : [name] + args
    return all.isEmpty ? format : String(format: format, arguments: all)
}
