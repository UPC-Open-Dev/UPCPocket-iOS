import Foundation

enum BundledJSONLoader {
    static func data(at jsonURL: URL) throws -> Data {
        let packedURL = jsonURL.deletingPathExtension().appendingPathExtension("lzma")
        if FileManager.default.fileExists(atPath: packedURL.path) {
            do {
                let packed = try Data(contentsOf: packedURL, options: .mappedIfSafe)
                return try (packed as NSData).decompressed(using: .lzma) as Data
            } catch {
                guard FileManager.default.fileExists(atPath: jsonURL.path) else { throw error }
            }
        }
        return try Data(contentsOf: jsonURL, options: .mappedIfSafe)
    }

    static func data(named name: String, subdirectory: String? = nil, in bundle: Bundle = .main) throws -> Data {
        guard let root = bundle.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let directory = subdirectory.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
        return try data(at: directory.appendingPathComponent(name).appendingPathExtension("json"))
    }

    static func string(named name: String, subdirectory: String? = nil, in bundle: Bundle = .main) throws -> String {
        let data = try data(named: name, subdirectory: subdirectory, in: bundle)
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return text
    }
}
