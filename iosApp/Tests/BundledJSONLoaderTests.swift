import XCTest
@testable import UPCPocket

final class BundledJSONLoaderTests: XCTestCase {
    func testPackedBundleIncludesAllPublicJSONResources() throws {
        let files = FileManager.default
        let root = try XCTUnwrap(Bundle.main.resourceURL)
        for name in ["FacultyData", "DirectoryData", "AcademicCalendar2026_2027"] {
            XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("\(name).lzma").path))
            XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("\(name).json").path))
            _ = try JSONSerialization.jsonObject(with: BundledJSONLoader.data(named: name))
        }

        let curriculum = root.appendingPathComponent("CurriculumResources", isDirectory: true)
        let paths = try files.subpathsOfDirectory(atPath: curriculum.path)
        let packed = paths.filter { $0.hasSuffix(".lzma") }
        XCTAssertEqual(packed.count, 118)
        XCTAssertFalse(paths.contains { $0.hasSuffix(".json") })
        for path in packed {
            let raw = curriculum.appendingPathComponent(path).deletingPathExtension().appendingPathExtension("json")
            _ = try JSONSerialization.jsonObject(with: BundledJSONLoader.data(at: raw))
        }
    }

    func testPrefersPackedThenFallsBackToOriginalJSON() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let raw = directory.appendingPathComponent("fixture.json")
        let packed = directory.appendingPathComponent("fixture.lzma")
        let payload = Data(#"{"source":"packed"}"#.utf8)
        let fallback = Data(#"{"source":"source fixture"}"#.utf8)
        try (payload as NSData).compressed(using: .lzma).write(to: packed)
        try fallback.write(to: raw)

        XCTAssertEqual(try BundledJSONLoader.data(at: raw), payload)
        try Data([0xFF]).write(to: packed)
        XCTAssertEqual(try BundledJSONLoader.data(at: raw), fallback)
        try files.removeItem(at: raw)
        XCTAssertThrowsError(try BundledJSONLoader.data(at: raw))
    }
}
