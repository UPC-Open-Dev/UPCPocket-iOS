import SwiftUI

/// Pure SwiftUI Canvas hexagonal radar chart mapping [4.0, 5.0] to [0.25, 1.0] radius.
struct CourseEvalRadarChart: View {
    @Environment(\.appearance) private var appearance
    let dimensions: SixDimensions
    let ratingPublic: Bool
    let independentReviewerCount: Int
    let minIndependentReviews: Int

    var body: some View {
        let values = dimensions.asList
        let hasValidData = ratingPublic && dimensions.allPresent
        let accent = appearance.resolvedAccentColor

        VStack(spacing: 10) {
            ZStack {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let maxR = min(size.width, size.height) / 2
                    let count = 6

                    func pointAt(_ index: Int, ratio: CGFloat) -> CGPoint {
                        let angle = (-.pi / 2.0) + (2.0 * .pi * Double(index) / Double(count))
                        return CGPoint(
                            x: center.x + CGFloat(cos(angle)) * maxR * ratio,
                            y: center.y + CGFloat(sin(angle)) * maxR * ratio
                        )
                    }

                    for ringRatio in [CGFloat(0.25), 0.5, 0.75, 1.0] {
                        var ring = Path()
                        for i in 0..<count {
                            let pt = pointAt(i, ratio: ringRatio)
                            if i == 0 { ring.move(to: pt) } else { ring.addLine(to: pt) }
                        }
                        ring.closeSubpath()
                        context.stroke(ring, with: .color(Color(.separator).opacity(0.75)), lineWidth: 1)
                    }

                    for i in 0..<count {
                        var spoke = Path()
                        spoke.move(to: center)
                        spoke.addLine(to: pointAt(i, ratio: 1.0))
                        context.stroke(spoke, with: .color(Color(.separator).opacity(0.65)), lineWidth: 0.8)
                    }

                    if hasValidData {
                        var poly = Path()
                        for i in 0..<count {
                            let v = min(5.0, max(4.0, values[i] ?? 4.0))
                            let ratio = CGFloat(0.25 + (v - 4.0) * 0.75)
                            let pt = pointAt(i, ratio: ratio)
                            if i == 0 { poly.move(to: pt) } else { poly.addLine(to: pt) }
                        }
                        poly.closeSubpath()
                        context.fill(poly, with: .color(accent.opacity(0.24)))
                        context.stroke(poly, with: .color(accent), lineWidth: 2)

                        for i in 0..<count {
                            let v = min(5.0, max(4.0, values[i] ?? 4.0))
                            let ratio = CGFloat(0.25 + (v - 4.0) * 0.75)
                            let pt = pointAt(i, ratio: ratio)
                            context.fill(
                                Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)),
                                with: .color(accent)
                            )
                        }
                    }
                }
                .padding(32)

                let alignments: [Alignment] = [
                    .top, .topTrailing, .bottomTrailing, .bottom, .bottomLeading, .topLeading,
                ]
                ForEach(0..<courseEvalDimensionSpecs.count, id: \.self) { idx in
                    let spec = courseEvalDimensionSpecs[idx]
                    let scoreText = (hasValidData ? values[idx].map { " \(formatEvalScore($0))" } : nil) ?? ""
                    Text(spec.shortLabel + scoreText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, (idx == 1 || idx == 5) ? 44 : 0)
                        .padding(.bottom, (idx == 2 || idx == 4) ? 44 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignments[idx])
                }

                if !hasValidData {
                    Text("匿名评分需满 \(minIndependentReviews) 位独立同学评价后公开\n当前 \(independentReviewerCount) / \(minIndependentReviews)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemGroupedBackground).opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .frame(maxWidth: 268)
            .aspectRatio(1, contentMode: .fit)

            if hasValidData {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 6)], spacing: 6) {
                    ForEach(0..<courseEvalDimensionSpecs.count, id: \.self) { idx in
                        let spec = courseEvalDimensionSpecs[idx]
                        Text("\(spec.title) \(formatEvalScore(values[idx] ?? 4.0))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
