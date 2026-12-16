import Foundation

enum WebLink {
    // Finder may use Open With for a declared document type. Never treat an
    // arbitrary file, remote file URL or directory as a web document.
    static func localDocument(_ url: URL) -> Bool {
        guard url.isFileURL, url.host?.isEmpty != false || url.host == "localhost",
              ["html", "htm", "xhtml", "xht"].contains(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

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
