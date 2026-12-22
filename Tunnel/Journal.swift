import Foundation

final class Journal {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("journal.log")
    private let limit = 48_000

    func open() {
        try? Data().write(to: file)
    }

    func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data("\(stamp) \(line)\n".utf8))
    }

    func read() -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(limit) ? size - UInt64(limit) : 0)
        return (try? handle.readToEnd()) ?? Data()
    }

    func attach(to config: String) -> String {
        guard var root = try? JSONSerialization.jsonObject(with: Data(config.utf8)) as? JSON else { return config }
        root["log"] = ["loglevel": "warning", "access": "none", "error": file.path]
        return (try? Config.text(root)) ?? config
    }
}
