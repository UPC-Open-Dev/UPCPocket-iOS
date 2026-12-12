import UIKit
import XCTest
@testable import UPCPocket

@MainActor
final class CustomAppearanceTests: XCTestCase {
    func testCustomAccentHexAndOpacityClampingPersistence() {
        let suite = "CustomAppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AppearanceAccentHelper.normalizeHex(" 1a73e8 "), "#1A73E8")
        XCTAssertEqual(AppearanceAccentHelper.normalizeHex("#ff5500"), "#FF5500")
        XCTAssertNil(AppearanceAccentHelper.normalizeHex("#1234"))
        XCTAssertNil(AppearanceAccentHelper.normalizeHex("ZZZZZZ"))

        XCTAssertEqual(AppearanceModel.sanitizeOpacity(nil), AppearanceModel.defaultCustomBackgroundOpacity, accuracy: 0.0001)
        XCTAssertEqual(AppearanceModel.sanitizeOpacity(.nan), AppearanceModel.defaultCustomBackgroundOpacity, accuracy: 0.0001)
        XCTAssertEqual(AppearanceModel.sanitizeOpacity(0.01), AppearanceModel.minCustomBackgroundOpacity, accuracy: 0.0001)
        XCTAssertEqual(AppearanceModel.sanitizeOpacity(1.50), AppearanceModel.maxCustomBackgroundOpacity, accuracy: 0.0001)

        let model = AppearanceModel(defaults: defaults)
        model.accent = .custom
        model.customAccentHex = "2e7d32"
        model.customBackgroundOpacity = 0.05
        model.customCardBackgroundOpacity = 2.0

        let restored = AppearanceModel(defaults: defaults)
        XCTAssertEqual(restored.accent, .custom)
        XCTAssertEqual(restored.customAccentHex, "#2E7D32")
        XCTAssertEqual(restored.customBackgroundOpacity, AppearanceModel.minCustomBackgroundOpacity, accuracy: 0.0001)
        XCTAssertEqual(restored.customCardBackgroundOpacity, AppearanceModel.maxCustomBackgroundOpacity, accuracy: 0.0001)
    }

    func testCustomBackgroundStoreSaveExtractDownsampleAndClear() async throws {
        let suite = "CustomAppearanceTests.Store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("upcpocket-appearance-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CustomBackgroundStore(directoryURL: tempDir)
        let model = AppearanceModel(defaults: defaults, backgroundStore: store)

        // Unreadable bytes fail safely without modifying stored images.
        let invalid = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: invalid) }
        try Data([0x01, 0x02, 0x03, 0x04]).write(to: invalid)
        await model.importBackground(file: invalid, slot: .global)
        XCTAssertFalse(model.hasCustomBackground)
        XCTAssertNotNil(model.backgroundError)

        // Render a vivid large image and verify bounded JPEG save, seed extraction and reload.
        let size = CGSize(width: 2400, height: 1200)
        let renderer = UIGraphicsImageRenderer(size: size)
        let testImage = renderer.image { ctx in
            UIColor(red: 0.10, green: 0.45, blue: 0.90, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
            UIColor(red: 0.90, green: 0.25, blue: 0.20, alpha: 1).setFill()
            ctx.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        }
        let pngData = try XCTUnwrap(testImage.pngData())

        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: input) }
        try pngData.write(to: input)
        await model.importBackground(file: input, slot: .global)
        XCTAssertTrue(model.hasCustomBackground)
        XCTAssertNil(model.backgroundError)
        XCTAssertFalse(model.extractedBackgroundHexes.isEmpty)
        for hex in model.extractedBackgroundHexes {
            XCTAssertNotNil(AppearanceAccentHelper.normalizeHex(hex))
        }

        let savedCG = try XCTUnwrap(model.customBackgroundImage?.cgImage)
        XCTAssertLessThanOrEqual(max(savedCG.width, savedCG.height), CustomBackgroundSlot.global.maxEdgePixels)

        let storedURL = await store.fileURL(for: .global)
        let resourceValues = try storedURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)

        // Restore into a fresh model instance.
        let reloaded = AppearanceModel(defaults: defaults, backgroundStore: store)
        await reloaded.restoreCustomBackgrounds()
        XCTAssertTrue(reloaded.hasCustomBackground)
        XCTAssertFalse(reloaded.extractedBackgroundHexes.isEmpty)

        await reloaded.clearBackground(slot: .global)
        XCTAssertFalse(reloaded.hasCustomBackground)
        XCTAssertTrue(reloaded.extractedBackgroundHexes.isEmpty)
        let stillExists = await store.exists(for: .global)
        XCTAssertFalse(stillExists)
    }

    @MainActor
    func testLoadDecodedImageRespectsMaxEdgeAndMatchesRestoredDimensions() async throws {
        let suite = "upcpocket.test.decoded.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CustomBackgroundStore(directoryURL: tempDir)
        let model = AppearanceModel(defaults: defaults, backgroundStore: store)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 120))
        let image = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
        }
        let pngData = try XCTUnwrap(image.pngData())
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: input) }
        try pngData.write(to: input)
        await model.importBackground(file: input, slot: .global)

        let url = await store.fileURL(for: .global)
        let decoded = CustomBackgroundStore.loadDecodedImage(
            from: url,
            maxEdgePixels: CustomBackgroundSlot.global.maxEdgePixels
        )
        let decodedCG = try XCTUnwrap(decoded?.cgImage)
        XCTAssertEqual(decodedCG.width, model.customBackgroundImage?.cgImage?.width)
        XCTAssertEqual(decodedCG.height, model.customBackgroundImage?.cgImage?.height)

        let originalPixels = try pixels(of: decodedCG)
        await model.restoreCustomBackgrounds()
        let preparedCG = try XCTUnwrap(model.customBackgroundImage?.cgImage)
        XCTAssertEqual(try pixels(of: preparedCG), originalPixels)

        model.accent = .custom
        let previousHex = AppearanceAccentHelper.hexString(from: model.resolvedAccentColor)
        model.customAccentHex = "#E8710A"
        XCTAssertEqual(model.customAccentHex, "#E8710A")
        XCTAssertNotEqual(AppearanceAccentHelper.hexString(from: model.resolvedAccentColor), previousHex)
    }

    private func pixels(of image: CGImage) throws -> Data {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bytesPerRow = image.width * 4
        var pixels = Data(count: bytesPerRow * image.height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }
}
