import Foundation

/// CodeX Status defaults to Simplified Chinese independently
/// of macOS's global language. Never localize persistence IDs or detector tokens.
enum L10n {
    static let locale = Locale(identifier: "zh-Hans")
    private static let chineseBundle: Bundle = {
        guard let path = Bundle.main.path(forResource: "zh-Hans", ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }()

    static func text(_ key: String) -> String {
        chineseBundle.localizedString(forKey: key, value: key, table: "Localizable")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }
}
