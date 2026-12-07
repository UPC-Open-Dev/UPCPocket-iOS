import SwiftUI
import UPCPocketKit

private struct CampusMapPrebakedGeometry {
    let centerLon: Double
    let centerLat: Double
    let longitudeScale: Double
    let unitScale: Double
    let areasPath: Path
    let buildingsPath: Path
    let roadsPath: Path

    static func build(for campus: MapCampus) -> CampusMapPrebakedGeometry {
        let centerLon = (campus.west + campus.east) / 2
        let centerLat = (campus.south + campus.north) / 2
        let longitudeScale = cos(centerLat * .pi / 180)
        let span = max((campus.east - campus.west) * longitudeScale, campus.north - campus.south)
        let unitScale = span > 0 ? 1000.0 / span : 1.0

        var areas = Path()
        var buildings = Path()
        var roads = Path()

        for shape in campus.geometry {
            let points = shape.displayPoints
            guard let first = points.first, points.count > 1 else { continue }
            var sub = Path()
            sub.move(to: CGPoint(
                x: (first.lon - centerLon) * longitudeScale * unitScale,
                y: -(first.lat - centerLat) * unitScale
            ))
            for pt in points.dropFirst() {
                sub.addLine(to: CGPoint(
                    x: (pt.lon - centerLon) * longitudeScale * unitScale,
                    y: -(pt.lat - centerLat) * unitScale
                ))
            }
            if shape.kind == "building" {
                sub.closeSubpath()
                buildings.addPath(sub)
            } else if shape.kind == "area" || shape.kind == "water" {
                sub.closeSubpath()
                areas.addPath(sub)
            } else {
                roads.addPath(sub)
            }
        }

        return CampusMapPrebakedGeometry(
            centerLon: centerLon,
            centerLat: centerLat,
            longitudeScale: longitudeScale,
            unitScale: unitScale,
            areasPath: areas,
            buildingsPath: buildings,
            roadsPath: roads
        )
    }
}

private final class CampusMapGeometryCache: @unchecked Sendable {
    static let shared = CampusMapGeometryCache()

    private struct Key: Hashable {
        let campusID: String
        let campusIdentity: ObjectIdentifier
    }

    private let lock = NSLock()
    private var entries: [Key: CampusMapPrebakedGeometry] = [:]

    func geometry(for campus: MapCampus) -> CampusMapPrebakedGeometry {
        let key = Key(campusID: campus.id, campusIdentity: ObjectIdentifier(campus))
        lock.lock()
        if let existing = entries[key] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let built = CampusMapPrebakedGeometry.build(for: campus)
        lock.lock()
        if let existing = entries[key] {
            lock.unlock()
            return existing
        }
        if entries.count >= 8 {
            entries.removeAll(keepingCapacity: true)
        }
        entries[key] = built
        lock.unlock()
        return built
    }
}

struct CampusMapCanvas: View {
    let data: MapCampus
    let route: MapRoute?
    let progressPosition: CampusRoutePosition?
    let start: MapPlace?
    let end: MapPlace?
    let userLocation: MapPoint?
    let headingDegrees: Double?
    let scale: CGFloat
    let offset: CGSize

    var body: some View {
        let prebaked = CampusMapGeometryCache.shared.geometry(for: data)
        ZStack(alignment: .topTrailing) {
            Canvas { context, size in
                let centerLon = prebaked.centerLon
                let centerLat = prebaked.centerLat
                let longitudeScale = prebaked.longitudeScale
                let fit = min(
                    size.width / ((data.east - data.west) * longitudeScale),
                    size.height / (data.north - data.south)
                ) * 0.95 * scale
                let drawScale = fit / prebaked.unitScale

                func xy(_ point: MapPoint) -> CGPoint {
                    CGPoint(
                        x: size.width / 2 + offset.width + (point.lon - centerLon) * longitudeScale * fit,
                        y: size.height / 2 + offset.height - (point.lat - centerLat) * fit
                    )
                }

                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.green.opacity(0.08)))
                var mapContext = context
                mapContext.translateBy(x: size.width / 2 + offset.width, y: size.height / 2 + offset.height)
                mapContext.scaleBy(x: drawScale, y: drawScale)
                mapContext.fill(prebaked.areasPath, with: .color(Color.green.opacity(0.12)))
                mapContext.fill(prebaked.buildingsPath, with: .color(Color.gray.opacity(0.35)))
                mapContext.stroke(
                    prebaked.roadsPath,
                    with: .color(Color.gray.opacity(0.55)),
                    lineWidth: 1.0 / max(0.0001, drawScale)
                )

                if let route, route.points.count > 1 {
                    let points = route.points.map(xy)
                    if let progressPosition {
                        drawActiveRoute(points: points, route: route, progress: progressPosition, xy: xy, context: context)
                    } else {
                        drawRoute(points: points, route: route, alpha: 1.0, context: context)
                    }
                }

                if let point = start?.displayPoint { dot(xy(point), color: .teal, radius: 5, context: context) }
                if let point = end?.displayPoint { dot(xy(point), color: .red, radius: 5.5, context: context) }
                if let point = userLocation {
                    let center = xy(point)
                    if let headingDegrees {
                        drawHeadingCone(at: center, degrees: headingDegrees, context: context)
                    }
                    let ring = CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
                    context.fill(Path(ellipseIn: ring), with: .color(Color.blue.opacity(0.20)))
                    dot(center, color: .white, radius: 6, context: context)
                    dot(center, color: .blue, radius: 4.2, context: context)
                }
            }
            .accessibilityLabel("校园离线地图，正北朝上")

            VStack(spacing: 1) {
                Image(systemName: "location.north.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Text("N")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(8)
            .accessibilityLabel("正北方向标")
        }
    }

    private func drawRoute(points: [CGPoint], route: MapRoute, alpha: Double, context: GraphicsContext) {
        let bikeStart = Int(route.bikeFromIndex)
        let walkStart = Int(route.walkFromIndex)
        if points.indices.contains(bikeStart) {
            let bikeEnd = points.indices.contains(walkStart) ? walkStart : points.count - 1
            stroke(Array(points[...bikeStart]), color: Color.orange.opacity(alpha), dash: [5, 4], context: context)
            stroke(Array(points[bikeStart...bikeEnd]), color: Color.blue.opacity(alpha), context: context)
            if bikeStart > 0 { dot(points[bikeStart], color: Color.blue.opacity(alpha), radius: 5, context: context) }
            if points.indices.contains(walkStart) {
                stroke(Array(points[walkStart...]), color: Color.orange.opacity(alpha), dash: [5, 4], context: context)
                dot(points[walkStart], color: Color.orange.opacity(alpha), radius: 5, context: context)
            }
        } else {
            stroke(points, color: Color.teal.opacity(alpha), context: context)
        }
    }

    private func drawActiveRoute(
        points: [CGPoint],
        route: MapRoute,
        progress: CampusRoutePosition,
        xy: (MapPoint) -> CGPoint,
        context: GraphicsContext
    ) {
        let splitPoint = xy(progress.point)
        let seg = min(max(0, progress.segmentIndex), points.count - 2)
        let walkedPoints = Array(points[...seg]) + [splitPoint]
        stroke(walkedPoints, color: Color.gray.opacity(0.45), context: context)

        let remainingPoints = [splitPoint] + Array(points[(seg + 1)...])
        let bikeStart = Int(route.bikeFromIndex)
        let walkStart = Int(route.walkFromIndex)
        let color: Color = if points.indices.contains(walkStart) && seg >= walkStart {
            .orange
        } else if points.indices.contains(bikeStart) && seg >= bikeStart {
            .blue
        } else {
            .teal
        }
        let dashed = (points.indices.contains(walkStart) && seg >= walkStart)
        stroke(remainingPoints, color: color, dash: dashed ? [5, 4] : [], context: context)
    }

    private func drawHeadingCone(at center: CGPoint, degrees: Double, context: GraphicsContext) {
        let radians = (degrees - 90.0) * .pi / 180.0
        let spread = 24.0 * .pi / 180.0
        let length: CGFloat = 22
        var cone = Path()
        cone.move(to: center)
        cone.addLine(to: CGPoint(
            x: center.x + cos(radians - spread) * length,
            y: center.y + sin(radians - spread) * length
        ))
        cone.addLine(to: CGPoint(
            x: center.x + cos(radians + spread) * length,
            y: center.y + sin(radians + spread) * length
        ))
        cone.closeSubpath()
        context.fill(cone, with: .color(Color.blue.opacity(0.28)))
    }

    private func stroke(_ points: [CGPoint], color: Color, dash: [CGFloat] = [], context: GraphicsContext) {
        guard points.count > 1 else { return }
        var path = Path()
        path.addLines(points)
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: dash))
    }

    private func dot(_ point: CGPoint, color: Color, radius: CGFloat, context: GraphicsContext) {
        let frame = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: frame), with: .color(color))
    }
}
