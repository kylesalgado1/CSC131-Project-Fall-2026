import SwiftUI

/// Draws one `RadarScene` (Traffic Radar contract, section 4.5): the dashed distance arcs with
/// their labels, the route ahead coloured by stretch with a soft glow under it, a diamond with
/// a halo and a distance label where each congestion zone starts, and the vehicle arrow fixed
/// at the bottom centre. It decides nothing: positions come from `RadarScopeLayout`, colours
/// from `RadarPalette`, and everything else from the scene.
///
/// Unknown traffic arrives as one gray run with no markers, so nothing here can draw it green.
/// Nothing sweeps, flashes or loops.
struct RadarScopeCanvas: View {
    /// What to draw, in the unit frame.
    let scene: RadarScene

    /// The route line's width.
    static let routeWidth: CGFloat = 4
    /// The width of the soft glow under the route line.
    static let glowWidth: CGFloat = 14
    /// The glow's strength under a stretch whose traffic is known.
    static let glowOpacity: Double = 0.45
    /// The glow's strength under a route whose traffic is unknown: fainter, so gray stays dull.
    static let unknownGlowOpacity: Double = 0.18

    var body: some View {
        Canvas { context, size in
            let arcLabels = scene.arcs.map { context.resolve(Self.arcLabel($0.label)) }
            let arcSizes = arcLabels.map { $0.measure(in: size) }
            let layout = RadarScopeLayout(size: size, arcLabelHeight: arcSizes.map(\.height).max() ?? 0)
            let arcFrames = layout.arcLabelFrames(radii: scene.arcs.map(\.radius), sizes: arcSizes)

            drawArcs(in: &context, layout: layout)
            for (label, frame) in zip(arcLabels, arcFrames) {
                if let frame {
                    context.draw(label, in: frame)
                }
            }
            drawRoute(in: &context, layout: layout)
            drawMarkers(in: &context, size: size, layout: layout, avoiding: arcFrames.compactMap { $0 })
            drawVehicle(in: &context, layout: layout)
        }
    }

    // MARK: Parts

    private func drawArcs(in context: inout GraphicsContext, layout: RadarScopeLayout) {
        for arc in scene.arcs {
            context.stroke(
                Self.path(through: layout.arcPoints(radius: arc.radius)),
                with: .color(RadarPalette.arc),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 6])
            )
        }
    }

    /// The glow of every run first, then the lines, so one run's glow never dims the next
    /// run's line where they meet.
    private func drawRoute(in context: inout GraphicsContext, layout: RadarScopeLayout) {
        let runs = scene.runs.map { run in
            (
                color: RadarPalette.color(for: run.tone),
                glow: run.tone == .unknown ? Self.unknownGlowOpacity : Self.glowOpacity,
                path: Self.path(through: run.points.map { layout.point($0.position) })
            )
        }
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 6))
            for run in runs {
                layer.stroke(run.path, with: .color(run.color.opacity(run.glow)), style: StrokeStyle(lineWidth: Self.glowWidth, lineCap: .round, lineJoin: .round))
            }
        }
        for run in runs {
            context.stroke(run.path, with: .color(run.color), style: StrokeStyle(lineWidth: Self.routeWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawMarkers(in context: inout GraphicsContext, size: CGSize, layout: RadarScopeLayout, avoiding: [CGRect]) {
        let centers = scene.markers.map { layout.point($0.position) }
        let labels = scene.markers.map { context.resolve(Self.markerLabel($0.label)) }
        let sizes = labels.map { $0.measure(in: size) }
        let frames = layout.markerLabelFrames(markers: centers, sizes: sizes, diamondSize: RadarLightLayout.diamondSize, avoiding: avoiding)
        var diamond = context.resolve(Image("RadarDiamond", bundle: .module).renderingMode(.template))
        for (index, marker) in scene.markers.enumerated() {
            let center = centers[index]
            let color = RadarPalette.color(for: marker.severity)
            let halo = RadarLightLayout.diamondSize
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)),
                with: .radialGradient(Gradient(colors: [color.opacity(0.5), color.opacity(0)]), center: center, startRadius: 2, endRadius: halo)
            )
            diamond.shading = .color(color)
            context.draw(diamond, at: center)
            if let frame = frames[index] {
                // A dark backing, so the label reads where the route runs under it.
                let backing = frame.insetBy(dx: -4, dy: -2)
                context.fill(Path(roundedRect: backing, cornerRadius: backing.height / 2), with: .color(RadarPalette.backgroundTop.opacity(0.78)))
                context.draw(labels[index], in: frame)
            }
        }
    }

    private func drawVehicle(in context: inout GraphicsContext, layout: RadarScopeLayout) {
        let radius = RadarScopeLayout.ringRadius
        let ring = Path(ellipseIn: CGRect(x: layout.vehicle.x - radius, y: layout.vehicle.y - radius, width: radius * 2, height: radius * 2))
        context.fill(ring, with: .color(Color.white.opacity(0.06)))
        context.stroke(ring, with: .color(Color.white.opacity(0.22)), lineWidth: 1)
        context.draw(context.resolve(Image("RadarArrow", bundle: .module)), at: layout.vehicle)
    }

    // MARK: Text and paths

    /// An arc's label: small, in the arcs' muted colour.
    static func arcLabel(_ text: String) -> Text {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundColor(RadarPalette.arcLabel)
    }

    /// A marker's distance label: bright, so it reads beside its diamond.
    static func markerLabel(_ text: String) -> Text {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundColor(RadarPalette.title)
    }

    /// One open line through the points in order.
    static func path(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }
}
