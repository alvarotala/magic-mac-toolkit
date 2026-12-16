import Foundation

enum WebLink {
    /// Same validation for AX attributes, pasted URLs and the final launch request.
    static func validated(_ value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("\\"), !text.contains(where: { $0.isWhitespace }),
              text.rangeOfCharacter(from: .controlCharacters) == nil,
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
