import Foundation

private struct PackagingError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func jsonPaths(in directory: URL) throws -> [String] {
    let paths = try FileManager.default.subpathsOfDirectory(atPath: directory.path)
    return paths.filter { $0.hasSuffix(".json") }.sorted()
}

private func pack(_ relativePath: String, sourceRoot: URL, bundle: URL) throws {
    let files = FileManager.default
    let source = sourceRoot.appendingPathComponent(relativePath)
    let raw = bundle.appendingPathComponent(relativePath)
    let packed = raw.deletingPathExtension().appendingPathExtension("lzma")
    let original = try Data(contentsOf: source, options: .mappedIfSafe)
    let hasRaw = files.fileExists(atPath: raw.path)
    let hasPacked = files.fileExists(atPath: packed.path)
    guard hasRaw || hasPacked else {
        throw PackagingError("Missing bundled JSON: \(relativePath)")
    }
    if hasRaw, try Data(contentsOf: raw, options: .mappedIfSafe) != original {
        throw PackagingError("Copied JSON differs from its source: \(relativePath)")
    }
    let existing: Data? = hasPacked ? try? Data(contentsOf: packed).withLZMADecoded() : nil
    if existing != original {
        let encoded = try (original as NSData).compressed(using: .lzma) as Data
        guard try encoded.withLZMADecoded() == original else {
            throw PackagingError("LZMA round trip differs from source: \(relativePath)")
        }
        try encoded.write(to: packed, options: .atomic)
    }
    if hasRaw { try files.removeItem(at: raw) }
}

private extension Data {
    func withLZMADecoded() throws -> Data {
        try (self as NSData).decompressed(using: .lzma) as Data
    }
}

do {
    let arguments = CommandLine.arguments
    guard arguments.count == 5 else {
        throw PackagingError("Expected bundle directory, shared source directory, extra source directory, and extra relative paths")
    }
    let bundle = URL(fileURLWithPath: arguments[1], isDirectory: true)
    let sharedSources = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let curriculumFolder = "CurriculumResources"
    let curriculum = try jsonPaths(in: sharedSources.appendingPathComponent(curriculumFolder, isDirectory: true))
    guard !curriculum.isEmpty else { throw PackagingError("Missing curriculum JSON resources") }
    let sharedPaths = ["FacultyData.json", "DirectoryData.json", "AcademicCalendar2026_2027.json"]
        + curriculum.map { "\(curriculumFolder)/\($0)" }
    for path in sharedPaths { try pack(path, sourceRoot: sharedSources, bundle: bundle) }

    let extraPaths = arguments[4].split(whereSeparator: \.isWhitespace).map(String.init).sorted()
    if !extraPaths.isEmpty {
        guard !arguments[3].isEmpty else { throw PackagingError("Missing extra JSON source directory") }
        let extraSources = URL(fileURLWithPath: arguments[3], isDirectory: true)
        for path in extraPaths { try pack(path, sourceRoot: extraSources, bundle: bundle) }
    }
    print("Verified \(sharedPaths.count + extraPaths.count) losslessly packed JSON resources.")
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(EXIT_FAILURE)
}
