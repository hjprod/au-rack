import Foundation

/// Localized string. The English text is the key; translations live in
/// Resources/<lang>.lproj/Localizable.strings (English is the development language).
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/// Localized format string (printf-style placeholders: %@, %ld, %u, %.1f…).
func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}
