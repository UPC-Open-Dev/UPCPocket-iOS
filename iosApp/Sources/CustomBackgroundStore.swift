import Foundation
import ImageIO
import UIKit

enum CustomBackgroundSlot: String, CaseIterable, Sendable {
    case global
    case campusCard

    var fileName: String {
        switch self {
        case .global: "custom_background.jpg"
        case .campusCard: "custom_card_background.jpg"
        }
    }

    var tempFileName: String {
        "\(fileName).tmp"
    }

    var maxEdgePixels: Int {
        switch self {
        case .global: 1920
        case .campusCard: 1280
        }
    }
}

enum CustomBackgroundError: Error, Equatable, Sendable {
    case unreadableImage
    case saveFailed
}

enum CustomBackgroundInput: Sendable {
    case data(Data)
    case file(URL)
}

struct CustomBackgroundOutput: @unchecked Sendable {
    let image: UIImage
    let extractedHexes: [String]
}

actor CustomBackgroundStore {
    // One cleanup per process, before either restoration or the first transfer in any window.
    static let importDirectory = prepareImports(in: FileManager.default.temporaryDirectory)

    static func prepareImports(in parent: URL) -> URL {
        let folder = parent.appendingPathComponent("UPCPocketPhotoImports", isDirectory: true)
        let manager = FileManager.default
        if let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) {
            for file in files where UUID(uuidString: file.lastPathComponent) != nil {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                try? manager.removeItem(at: file)
            }
        }
        return folder
    }

    let directoryURL: URL

    init(directoryURL: URL = CustomBackgroundStore.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
    }

    static func defaultDirectoryURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("UPCPocketAppearance", isDirectory: true)
    }

    func fileURL(for slot: CustomBackgroundSlot) -> URL {
        directoryURL.appendingPathComponent(slot.fileName, isDirectory: false)
    }

    func exists(for slot: CustomBackgroundSlot) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: slot).path)
    }

    func load(for slot: CustomBackgroundSlot) -> UIImage? {
        Self.loadDecodedImage(from: fileURL(for: slot), maxEdgePixels: slot.maxEdgePixels)
    }

    func loadForDisplay(_ slot: CustomBackgroundSlot) -> CustomBackgroundOutput? {
        _ = Self.importDirectory
        // A terminated save can leave a staged JPEG alongside the last committed image.
        try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(slot.tempFileName))
        guard let image = load(for: slot) else { return nil }
        let seeds = slot == .global ? Self.extractSeedHexes(from: image, maxColors: 4) : []
        return CustomBackgroundOutput(image: image.preparingForDisplay() ?? image, extractedHexes: seeds)
    }

    nonisolated static func loadDecodedImage(from target: URL, maxEdgePixels: Int) -> UIImage? {
        guard FileManager.default.fileExists(atPath: target.path),
              let cgImage = decodeBoundedCGImage(from: .file(target), maxEdgePixels: maxEdgePixels) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    func extractSeedsFromSaved(for slot: CustomBackgroundSlot = .global, maxColors: Int = 4) -> [String] {
        guard let image = load(for: slot) else { return [] }
        return Self.extractSeedHexes(from: image, maxColors: maxColors)
    }

    func save(data: Data, for slot: CustomBackgroundSlot) -> Result<CustomBackgroundOutput, CustomBackgroundError> {
        save(.data(data), for: slot)
    }

    func save(_ input: CustomBackgroundInput, for slot: CustomBackgroundSlot) -> Result<CustomBackgroundOutput, CustomBackgroundError> {
        guard let cgImage = Self.decodeBoundedCGImage(from: input, maxEdgePixels: slot.maxEdgePixels) else {
            return .failure(.unreadableImage)
        }
        let image = UIImage(cgImage: cgImage)
        guard let encoded = image.jpegData(compressionQuality: 0.90), !encoded.isEmpty else {
            return .failure(.saveFailed)
        }

        let fileManager = FileManager.default
        let tempURL = directoryURL.appendingPathComponent(slot.tempFileName, isDirectory: false)
        let targetURL = fileURL(for: slot)
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            Self.excludeFromBackup(directoryURL)

            try encoded.write(to: tempURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if fileManager.fileExists(atPath: targetURL.path) {
                _ = try fileManager.replaceItemAt(targetURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: targetURL)
            }
            try? fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: targetURL.path
            )
            Self.excludeFromBackup(targetURL)

            let hexes = slot == .global ? Self.extractSeedHexes(from: image, maxColors: 4) : []
            return .success(CustomBackgroundOutput(image: image.preparingForDisplay() ?? image, extractedHexes: hexes))
        } catch {
            try? fileManager.removeItem(at: tempURL)
            return .failure(.saveFailed)
        }
    }

    func clear(for slot: CustomBackgroundSlot) -> Bool {
        let fileManager = FileManager.default
        let targetURL = fileURL(for: slot)
        let tempURL = directoryURL.appendingPathComponent(slot.tempFileName, isDirectory: false)
        var targetRemoved = true
        if fileManager.fileExists(atPath: targetURL.path) {
            do {
                try fileManager.removeItem(at: targetURL)
            } catch {
                targetRemoved = false
            }
        }
        try? fileManager.removeItem(at: tempURL)
        return targetRemoved
    }

    nonisolated static func extractSeedHexes(from image: UIImage, maxColors: Int = 4) -> [String] {
        guard maxColors > 0, let cgImage = image.cgImage else { return [] }
        let sampleSize = 48
        let width = min(sampleSize, max(1, cgImage.width))
        let height = min(sampleSize, max(1, cgImage.height))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return []
        }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        struct Bucket {
            var count = 0
            var score = 0.0
            var rSum = 0.0
            var gSum = 0.0
            var bSum = 0.0
        }

        var buckets: [Int: Bucket] = [:]
        var fallbackBuckets: [Int: Bucket] = [:]

        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = bytes[index + 3]
            if alpha < 128 { continue }
            let r = Double(bytes[index]) / 255.0
            let g = Double(bytes[index + 1]) / 255.0
            let b = Double(bytes[index + 2]) / 255.0

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let saturation = maxC > 0 ? delta / maxC : 0
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b

            let qr = min(7, Int(r * 7.99))
            let qg = min(7, Int(g * 7.99))
            let qb = min(7, Int(b * 7.99))
            let key = (qr << 6) | (qg << 3) | qb

            var fb = fallbackBuckets[key, default: Bucket()]
            fb.count += 1
            fb.score += 1.0
            fb.rSum += r
            fb.gSum += g
            fb.bSum += b
            fallbackBuckets[key] = fb

            // Prefer expressive chromatic colors that work well as UI accent seeds.
            guard saturation >= 0.16, luminance >= 0.10, luminance <= 0.90 else { continue }
            var bucket = buckets[key, default: Bucket()]
            bucket.count += 1
            bucket.score += 0.5 + saturation * 2.0
            bucket.rSum += r
            bucket.gSum += g
            bucket.bSum += b
            buckets[key] = bucket
        }

        let source = buckets.isEmpty ? fallbackBuckets : buckets
        let ranked = source.values
            .filter { $0.count > 0 }
            .sorted { $0.score > $1.score }
            .map { bucket -> (r: Double, g: Double, b: Double) in
                let c = Double(bucket.count)
                return (bucket.rSum / c, bucket.gSum / c, bucket.bSum / c)
            }

        var chosen: [(r: Double, g: Double, b: Double)] = []
        for candidate in ranked {
            let distinct = chosen.allSatisfy { existing in
                let dr = candidate.r - existing.r
                let dg = candidate.g - existing.g
                let db = candidate.b - existing.b
                return (dr * dr + dg * dg + db * db) >= 0.035
            }
            if distinct {
                chosen.append(candidate)
                if chosen.count >= maxColors { break }
            }
        }
        return chosen.map {
            AppearanceAccentHelper.formatHex(r: $0.r, g: $0.g, b: $0.b)
        }
    }

    private nonisolated static func decodeBoundedCGImage(from input: CustomBackgroundInput, maxEdgePixels: Int) -> CGImage? {
        let source: CGImageSource?
        switch input {
        case .data(let data): source = CGImageSourceCreateWithData(data as CFData, nil)
        case .file(let url): source = CGImageSourceCreateWithURL(url as CFURL, nil)
        }
        guard let source, CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxEdgePixels),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private nonisolated static func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }
}
