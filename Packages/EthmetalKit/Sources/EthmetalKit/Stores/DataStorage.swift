import Foundation
import Synchronization

/// Somewhere to keep small files by name.
public protocol DataStorage: Sendable {
    func load(_ key: String) throws -> Data?
    func save(_ data: Data, for key: String) throws
    /// Sets a file that can't be read aside under another name, so writing a new one doesn't lose it.
    func setAside(_ key: String) throws
}

/// JSON files in Application Support. iOS keeps them encrypted while the device is locked.
public struct FileStorage: DataStorage {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/ETHmetal`, inside the app's sandbox.
    public static var applicationSupport: FileStorage {
        FileStorage(directory: .applicationSupportDirectory.appending(path: "ETHmetal", directoryHint: .isDirectory))
    }

    private func url(_ key: String) -> URL {
        directory.appending(path: "\(key).json")
    }

    public func load(_ key: String) throws -> Data? {
        do {
            return try Data(contentsOf: url(key))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ data: Data, for key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url(key), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url(key), options: .atomic)
        #endif
    }

    public func setAside(_ key: String) throws {
        let stamp = Date.now.formatted(.iso8601.timeSeparator(.omitted))
        try FileManager.default.moveItem(at: url(key), to: directory.appending(path: "\(key)-unreadable-\(stamp).json"))
    }
}

/// For tests, previews and demos.
public final class InMemoryStorage: DataStorage {
    private let files = Mutex<[String: Data]>([:])

    public init(_ files: [String: Data] = [:]) {
        self.files.withLock { $0 = files }
    }

    public var keys: Set<String> { files.withLock { Set($0.keys) } }

    public func load(_ key: String) throws -> Data? {
        files.withLock { $0[key] }
    }

    public func save(_ data: Data, for key: String) throws {
        files.withLock { $0[key] = data }
    }

    public func setAside(_ key: String) throws {
        files.withLock { $0["\(key)-unreadable"] = $0.removeValue(forKey: key) }
    }
}
