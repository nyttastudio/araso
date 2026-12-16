import Foundation

/// A language read from the keys as typed, next to English: `settings.json`'s `"latinLanguages"`
/// (`["english"]` by default; `["english", "norwegian"]` adds Norwegian). English is always in the
/// list: it is what a word is when nothing else reads it. The list picks `EnglishModel.shared`.
public enum LatinLanguage: String, Codable, CaseIterable, Sendable {
    case english
    /// Norwegian (bokmål): its words count as Latin (`norwegian_words.txt`), æ ø å are letters
    /// and its inflections (bilen, huset, kjøpte) are known from their stems. The letters æ ø å
    /// themselves are typed on the Norsk layout (`LatinLayout.norwegian`), a separate setting.
    case norwegian

    /// How the settings show it.
    public var name: String {
        switch self {
        case .english: return "English"
        case .norwegian: return "Norwegian"
        }
    }

    /// The list a settings file names: English always, the others in the order given, unknown
    /// names dropped. `nil` (no key) is the default.
    public static func list(from names: [String]?) -> [LatinLanguage] {
        var list: [LatinLanguage] = [.english]
        for name in names ?? [] {
            if let language = LatinLanguage(rawValue: name), !list.contains(language) { list.append(language) }
        }
        return list
    }
}
