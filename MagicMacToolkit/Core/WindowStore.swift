import CryptoKit
import Foundation

struct WindowStore {
    private let url: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "MagicMacToolkit", directoryHint: .isDirectory)) {
        self.url = directory.appending(path: "positions-v1.json")
    }

    func load() throws -> [SavedWindow] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let records = try JSONDecoder().decode([SavedWindow].self, from: Data(contentsOf: url))
        guard Set(records.map(\.id)).count == records.count,
              records.allSatisfy({ $0.positions.allSatisfy { $0.frame.isPlausible && $0.workArea.isPlausible } })
        else { throw CocoaError(.fileReadCorruptFile) }
        return records
    }

    func save(_ records: [SavedWindow]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records.filter { !$0.positions.isEmpty })
        try data.write(to: url, options: .atomic)
    }

    /// Window titles and accessibility identifiers can contain file paths or private text.
    static func key(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }
}
