import Foundation
import CoreGraphics
import UPCPocketKit

enum FloorPlanBuilding: String, CaseIterable, Identifiable, Sendable {
    case a, b

    var id: String { rawValue }
    var title: String { "\(rawValue.uppercased()) 栋" }
}

struct FloorPlanPoint: Decodable, Sendable {
    let x: Int
    let y: Int

    init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        x = try values.decode(Int.self)
        y = try values.decode(Int.self)
        guard values.isAtEnd else { throw FloorPlanCatalog.DataError.invalidLayout }
    }

    var position: CGPoint { CGPoint(x: x, y: y) }
}

struct FloorPlanArea: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable { case floor, stairs, elevator }
    let kind: Kind
    let points: [FloorPlanPoint]
}

struct FloorPlanRoom: Decodable, Sendable {
    let label: String
    let points: [FloorPlanPoint]
}

struct FloorPlanSheet: Decodable, Identifiable, Sendable {
    let id: String
    let level: String
    let buildingLevel: String?
    let sourcePage: Int
    let width: Int
    let height: Int
    let areas: [FloorPlanArea]
    let rooms: [FloorPlanRoom]
    let contours: [[FloorPlanPoint]]?

    var building: FloorPlanBuilding { id.hasPrefix("a-") ? .a : .b }
    var displayLevel: String { buildingLevel ?? "图注\(level)" }
    var size: CGSize { CGSize(width: width, height: height) }
}

struct FloorPlanLinework: Decodable, Sendable {
    let sourcePage: Int
    let sheetIds: [String]
    let width: Int
    let height: Int
    let contours: [[FloorPlanPoint]]
}

struct FloorPlanRoomMatch: Identifiable, Equatable, Sendable {
    let sheetID: String
    let roomIndex: Int
    let label: String
    let location: String

    var id: String { "\(sheetID)#\(roomIndex)" }
}

struct FloorPlanCatalog: Sendable {
    enum DataError: Error { case invalidLayout }

    static let officialSource = URL(string: "https://jwc.upc.edu.cn/2026/0830/c23036a498711/page.htm")!

    let sheets: [FloorPlanSheet]
    let shared: FloorPlanLinework
    private let roomsByNumber: [String: [FloorPlanRoomMatch]]

    private final class MainCache: @unchecked Sendable {
        let lock = NSLock()
        var value: FloorPlanCatalog?
    }

    private static let mainCache = MainCache()

    static func cachedMain() -> FloorPlanCatalog? {
        mainCache.lock.withLock { mainCache.value }
    }

    static func loadSharedAsync() async throws -> FloorPlanCatalog {
        if let cached = cachedMain() {
            return cached
        }
        return try await Task.detached(priority: .userInitiated) {
            try Self.load(bundle: .main)
        }.value
    }

    static func load(bundle: Bundle = .main) throws -> FloorPlanCatalog {
        if bundle === Bundle.main, let cached = cachedMain() {
            return cached
        }
        let decoder = JSONDecoder()

        func resource<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
            guard let url = bundle.url(forResource: name, withExtension: "json") else { throw DataError.invalidLayout }
            return try decoder.decode(type, from: Data(contentsOf: url, options: .mappedIfSafe))
        }

        let buildingA = try resource("ZhuoyueFloorA", as: [FloorPlanSheet].self)
        let buildingB = try resource("ZhuoyueFloorB", as: [FloorPlanSheet].self)
        let shared = try resource("ZhuoyueFloorPage5", as: FloorPlanLinework.self)
        let catalog = try FloorPlanCatalog(a: buildingA, b: buildingB, shared: shared)
        if bundle === Bundle.main {
            mainCache.lock.withLock {
                if mainCache.value == nil {
                    mainCache.value = catalog
                }
            }
        }
        return catalog
    }

    private init(a: [FloorPlanSheet], b: [FloorPlanSheet], shared: FloorPlanLinework) throws {
        let sheets = a + b
        guard !a.isEmpty, !b.isEmpty, a.allSatisfy({ $0.id.hasPrefix("a-") }),
              b.allSatisfy({ $0.id.hasPrefix("b-") }), Set(sheets.map(\.id)).count == sheets.count,
              shared.sourcePage == 5, shared.sheetIds == ["a-3", "b-3"], !shared.contours.isEmpty else {
            throw DataError.invalidLayout
        }
        for sheet in sheets {
            let usesShared = shared.sheetIds.contains(sheet.id)
            if usesShared {
                guard sheet.sourcePage == shared.sourcePage, sheet.width == shared.width, sheet.height == shared.height,
                      sheet.contours == nil, sheet.buildingLevel != nil else { throw DataError.invalidLayout }
            } else if sheet.contours?.isEmpty != false {
                throw DataError.invalidLayout
            }
            let polygons = sheet.areas.map(\.points) + sheet.rooms.map(\.points) + (sheet.contours ?? [])
            guard (1...20_000).contains(sheet.width), (1...20_000).contains(sheet.height), !sheet.rooms.isEmpty,
                  Self.valid(polygons, width: sheet.width, height: sheet.height) else { throw DataError.invalidLayout }
        }
        guard shared.sheetIds.allSatisfy({ id in sheets.contains { $0.id == id } }),
              Self.valid(shared.contours, width: shared.width, height: shared.height) else { throw DataError.invalidLayout }
        self.sheets = sheets
        self.shared = shared

        var index: [String: [FloorPlanRoomMatch]] = [:]
        for sheet in sheets {
            for (roomIndex, room) in sheet.rooms.enumerated() {
                let match = FloorPlanRoomMatch(sheetID: sheet.id, roomIndex: roomIndex, label: room.label,
                                               location: "\(sheet.building.title) · \(sheet.displayLevel)")
                for number in Set(Self.printedNumbers(room.label)) { index[number, default: []].append(match) }
            }
        }
        roomsByNumber = index
    }

    func sheets(for building: FloorPlanBuilding) -> [FloorPlanSheet] {
        sheets.filter { $0.building == building }
    }

    func search(_ text: String) -> [FloorPlanRoomMatch] {
        let numbers = Self.printedNumbers(text)
        guard !numbers.isEmpty, numbers.allSatisfy({ roomsByNumber[$0] != nil }) else { return [] }
        var seen: Set<String> = []
        return numbers.flatMap { roomsByNumber[$0] ?? [] }.filter { seen.insert($0.id).inserted }
    }

    private static func printedNumbers(_ text: String) -> [String] {
        let normalized = text.precomposedStringWithCompatibilityMapping.uppercased().filter { !$0.isWhitespace }
        return FloorPlanRoomNumberBridge.shared.matchOffsets(normalized: normalized).compactMap { offset in
            Range(NSRange(location: Int(offset.intValue), length: 4), in: normalized).map { String(normalized[$0]) }
        }
    }

    private static func valid(_ polygons: [[FloorPlanPoint]], width: Int, height: Int) -> Bool {
        polygons.allSatisfy { polygon in
            polygon.count >= 3 && polygon.allSatisfy { (0...width).contains($0.x) && (0...height).contains($0.y) }
        }
    }
}
