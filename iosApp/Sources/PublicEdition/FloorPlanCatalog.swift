import Foundation
import CoreGraphics
import UPCPocketKit

enum FloorPlanBuilding: String, CaseIterable, Identifiable, Sendable {
    case a, b, c2

    var id: String { rawValue }
    var title: String {
        switch self {
        case .a: return "卓越A"
        case .b: return "卓越B"
        case .c2: return "惟实楼（C2/2号实验楼）"
        }
    }
    var mapLabel: String {
        switch self {
        case .a: return "卓越A"
        case .b: return "卓越B"
        case .c2: return "惟实楼"
        }
    }
}

struct FloorPlanPoint: Decodable, Sendable {
    let x: Int
    let y: Int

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
    let contourMode: String?

    static let contourModeStroke = "stroke"

    var building: FloorPlanBuilding {
        if id.hasPrefix("a-") { return .a }
        if id.hasPrefix("c2-") { return .c2 }
        return .b
    }
    var usesStrokedContours: Bool {
        contourMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == Self.contourModeStroke
            && !(contours?.isEmpty ?? true)
    }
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
    let sheets: [FloorPlanSheet]
    let shared: FloorPlanLinework

    enum DataError: Error { case invalidLayout }

    static func cachedMain() -> FloorPlanCatalog? { nil }

    static func loadSharedAsync() async throws -> FloorPlanCatalog {
        throw PocketIssue.closedSource
    }

    static func load(bundle: Bundle = .main) throws -> FloorPlanCatalog {
        throw PocketIssue.closedSource
    }

    func sheets(for building: FloorPlanBuilding) -> [FloorPlanSheet] { [] }

    func search(_ text: String) -> [FloorPlanRoomMatch] { [] }
}
