import AppKit
import LokiCore
import SwiftUI

/// Port map: this Mac on the left, the machine on the right, one curve per service through its pill.
/// Dots travel along the curves that are up, faster when latency is lower; a slow curve is thick and
/// orange, a down one red and dashed. It animates only while the tab shows: the panel's views are
/// freed when it closes.
struct PortMap: View {
    let model: AppModel
    let name: String
    let machine: Machine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Curve = (CGPoint, CGPoint, CGPoint, CGPoint)
    private typealias Row = (name: String, ports: ResolvedPorts)

    private static let width: CGFloat = 312  // the panel's 340 minus its padding
    private static let rowHeight: CGFloat = 40
    private static let hubX: CGFloat = 26
    private static let hubRadius: CGFloat = 18
    private static let pillWidth: CGFloat = 132
    private static let pillShape = RoundedRectangle(cornerRadius: 15, style: .continuous)

    var body: some View {
        let rows: [Row] = machine.ports.map { (name: $0.key, ports: $0.value) }.sorted { $0.ports.local < $1.ports.local }
        let height = max(CGFloat(rows.count) * Self.rowHeight, 120)
        ScrollView {
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                    Canvas { context, _ in draw(context, rows, height, timeline.date) }
                }
                hub("laptopcomputer", label: "This Mac", color: .accentColor, x: Self.hubX, y: height / 2)
                hub("server.rack", label: name, color: machineColor, x: Self.width - Self.hubX, y: height / 2)
                ForEach(Array(rows.enumerated()), id: \.element.name) { i, row in
                    pill(row).position(x: Self.width / 2, y: rowY(i, rows.count, height))
                }
            }
            .frame(width: Self.width, height: height)
        }
        .frame(height: min(height, 340))
        HStack(spacing: 10) {
            legend("Up", .green)
            legend("Slow", .orange)
            legend("Down", .red)
            Spacer()
            Text("Click a service to open it").foregroundStyle(.secondary)
        }
        .font(.caption2)
    }

    // MARK: Pieces

    private var machineColor: Color {
        let c = model.counts
        if model.status.isEmpty { return .gray }
        return c.up + c.slow == 0 ? .red : c.down + c.slow > 0 ? .orange : .green
    }

    private func hub(_ symbol: String, label: String, color: Color, x: CGFloat, y: CGFloat) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.15))
            Circle().strokeBorder(color.opacity(0.7), lineWidth: 1.5)
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color)
        }
        .frame(width: Self.hubRadius * 2, height: Self.hubRadius * 2)
        .overlay(alignment: .bottom) {
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(width: 60).offset(y: 16)
        }
        .position(x: x, y: y)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func pill(_ row: Row) -> some View {
        let st = model.status[row.name] ?? ServiceStatus()
        let taken = model.portOwners[row.name]
        let color = taken != nil ? Color.orange : st.health.color
        return VStack(spacing: 0) {
            HStack(spacing: 3) {
                if taken != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Text(row.name).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption.weight(.medium))
            Text(":\(String(row.ports.local)) → \(String(row.ports.remote))\(st.latencyMs.map { " · \($0) ms" } ?? "")")
                .font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(width: Self.pillWidth, height: 30)
        // Opaque, so the dots seem to pass through the service
        .background(Color(nsColor: .windowBackgroundColor), in: Self.pillShape)
        .overlay(Self.pillShape.inset(by: 0.5).stroke(color.opacity(0.6), lineWidth: 1))
        .contentShape(Self.pillShape)
        .onTapGesture { openURL("http://localhost:\(row.ports.local)") }
        .contextMenu {
            Button("Open in browser") { openURL("http://localhost:\(row.ports.local)") }
            Button("Copy localhost:\(String(row.ports.local))") { copyToClipboard("localhost:\(row.ports.local)") }
        }
        .help(taken.map { "Port \(row.ports.local) is taken by \($0)" } ?? "Open http://localhost:\(row.ports.local)")
        .accessibilityElement(children: .combine)
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 3) { StatusDot(color: color, size: 6); Text(label) }
    }

    // MARK: Drawing

    private func rowY(_ i: Int, _ count: Int, _ height: CGFloat) -> CGFloat {
        (height - CGFloat(count) * Self.rowHeight) / 2 + (CGFloat(i) + 0.5) * Self.rowHeight
    }

    /// This Mac → pill, and pill → machine, as two S-curves.
    private func curves(y: CGFloat, hubY: CGFloat) -> (Curve, Curve) {
        let pillLeft = (Self.width - Self.pillWidth) / 2, pillRight = pillLeft + Self.pillWidth
        let a = CGPoint(x: Self.hubX + Self.hubRadius, y: hubY), b = CGPoint(x: pillLeft, y: y)
        let c = CGPoint(x: pillRight, y: y), d = CGPoint(x: Self.width - Self.hubX - Self.hubRadius, y: hubY)
        let bend = (b.x - a.x) / 2
        return ((a, CGPoint(x: a.x + bend, y: a.y), CGPoint(x: b.x - bend, y: b.y), b),
                (c, CGPoint(x: c.x + bend, y: c.y), CGPoint(x: d.x - bend, y: d.y), d))
    }

    private func draw(_ context: GraphicsContext, _ rows: [Row], _ height: CGFloat, _ now: Date) {
        let t = now.timeIntervalSinceReferenceDate
        for (i, row) in rows.enumerated() {
            let st = model.status[row.name] ?? ServiceStatus()
            let (left, right) = curves(y: rowY(i, rows.count, height), hubY: height / 2)
            var path = Path()
            for c in [left, right] {
                path.move(to: c.0)
                path.addCurve(to: c.3, control1: c.1, control2: c.2)
            }
            let style = switch st.health {
            case .up: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            case .slow: StrokeStyle(lineWidth: 3.5, lineCap: .round)
            case .down: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4])
            case .unknown: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 4])
            }
            context.stroke(path, with: .color(st.health.color.opacity(st.health == .up ? 0.45 : 0.75)), style: style)

            guard st.health == .up || st.health == .slow else { continue }
            // A lap takes 1.6 s at 0 ms and up to 5 s for a slow service; rows start out of step
            let lap = min(5, 1.6 + Double(st.latencyMs ?? 0) / 120)
            for k in 0..<3 {
                let u = (t / lap + Double(k) / 3 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1)
                // 0–0.42 along the left curve, hidden under the pill, then 0.58–1 along the right one
                let p: CGPoint
                if u < 0.42 { p = Self.point(left, u / 0.42) } else if u > 0.58 { p = Self.point(right, (u - 0.58) / 0.42) } else { continue }
                let r: CGFloat = st.health == .slow ? 2.8 : 2.2
                context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                             with: .color(st.health.color))
            }
        }
    }

    private static func point(_ c: Curve, _ t: Double) -> CGPoint {
        let s = 1 - t
        let a = s * s * s, b = 3 * s * s * t, d = 3 * s * t * t, e = t * t * t
        return CGPoint(x: a * c.0.x + b * c.1.x + d * c.2.x + e * c.3.x,
                       y: a * c.0.y + b * c.1.y + d * c.2.y + e * c.3.y)
    }
}
