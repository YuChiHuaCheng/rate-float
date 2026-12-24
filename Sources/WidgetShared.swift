import Foundation
import Darwin

struct WidgetSharedState: Codable {
    var selectedPair: CurrencyPair
    var quotes: [String: Quote]
    var targetReachedPairs: [String]
    var updatedAt: Date

    static let empty = WidgetSharedState(selectedPair: .usd, quotes: [:], targetReachedPairs: [], updatedAt: .distantPast)
}

enum WidgetSharedStore {
    static let directoryRelativePath = "Library/Application Support/CurrencyWidget"
    static let fileName = "widget-state.json"

    /// Resolves the real user home directory even inside a sandboxed WidgetKit extension.
    static func realUserHomeDirectory() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func stateFileURL(baseDirectory: URL? = nil) -> URL {
        let dir = baseDirectory ?? realUserHomeDirectory().appendingPathComponent(directoryRelativePath, isDirectory: true)
        return dir.appendingPathComponent(fileName, isDirectory: false)
    }

    static func load(baseDirectory: URL? = nil) -> WidgetSharedState {
        let url = stateFileURL(baseDirectory: baseDirectory)
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(WidgetSharedState.self, from: data) else {
            return .empty
        }
        return state
    }

    static func save(_ state: WidgetSharedState, baseDirectory: URL? = nil) {
        let url = stateFileURL(baseDirectory: baseDirectory)
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal: widget can still fetch live quotes independently.
        }
    }
}
