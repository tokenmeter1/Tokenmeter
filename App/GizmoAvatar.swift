import SwiftUI

/// Gizmo: the android from the Machine Room, with a gauge for a visor. Each evolution bolts on machinery; accessories
/// are drawn in layers. It bobs gently, blinks now and then, and hops when it says something new.
struct GizmoAvatar: View {
    let stage: Int
    let mood: GizmoMood
    var accessories: [GizmoAccessory] = []
    /// Changes when Gizmo says something new, to make it hop.
    var reaction: Date?
    /// Standing still, drawn again only when something changes: Gizmo in the corner of the pages.
    var still = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hop = false
    /// He moves for a few seconds after he comes into view, after he says something and while the pointer is on
    /// him, then stands still: nothing is drawn at rest. `wakes` counts the times he was woken.
    @State private var awake = false
    @State private var wakes = 0
    @State private var hovered = false

    private var resting: Bool { reduceMotion || still || !awake }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: resting)) { timeline in
            let clock = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let side = min(size.width, size.height)
                // Feet near the bottom, with room above for the antenna, hats and halos.
                let feet = CGPoint(x: size.width / 2, y: size.height / 2 + side * 0.43 - (hop ? side * 8 / 136 : 0))
                GizmoFigure.draw(context, feet: feet, size: side * 0.6, stage: stage, mood: mood,
                                 wearing: Set(accessories), clock: still ? 0 : clock, still: resting)
            }
        }
        .onAppear { wakes += 1 }
        .onHover { over in
            hovered = over
            wakes += 1
        }
        .task(id: wakes) {
            guard !still, wakes > 0 else { return }
            awake = true
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled, !hovered { awake = false }
        }
        .onChange(of: reaction) { _, _ in
            wakes += 1
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { hop = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { hop = false }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        let name = GizmoLevels.stages[min(stage, GizmoLevels.stages.count - 1)]
        let wearing = accessories.isEmpty ? "" : ", wearing " + accessories.map { $0.rawValue.lowercased() }.joined(separator: ", ")
        return "\(name), feeling \(mood.rawValue.lowercased())\(wearing)"
    }
}

/// Draws Gizmo front-on. The same figure as GizmoFigure.js on Linux; keep the two in step.
enum GizmoFigure {
    private static func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255, opacity: opacity)
    }

    private static let violet: UInt32 = 0x9675FF, blue: UInt32 = 0x48B8FF, pink: UInt32 = 0xF07FD2, green: UInt32 = 0x42D6A4
    private static let amber: UInt32 = 0xFFB45C, red: UInt32 = 0xFF6378, grey: UInt32 = 0x6C7A94, ink: UInt32 = 0xE8EDF7
    private static let gold: UInt32 = 0xFFD36B, visor: UInt32 = 0x121829, pack: UInt32 = 0x2A3650, steel: UInt32 = 0xC9D2E6
    private static let plate: UInt32 = 0xF2F4FB, torso: UInt32 = 0xE3E8F7, limb: UInt32 = 0xAEB8D4, vest: UInt32 = 0xFF9E3D

    /// Where the needle points (0 far left, 1 far right) and the dial's colour.
    private static func gauge(_ mood: GizmoMood) -> (needle: Double, dial: UInt32) {
        switch mood {
        case .asleep, .bored: return (0.08, grey)
        case .content: return (0.3, blue)
        case .busy: return (0.5, blue)
        case .concerned: return (0.72, amber)
        case .overwhelmed: return (0.94, red)
        }
    }

    /// Gizmo with its feet at `feet`, `s` points from feet to the top of its head.
    static func draw(_ context: GraphicsContext, feet: CGPoint, size s: CGFloat, stage rawStage: Int, mood: GizmoMood,
                     wearing: Set<GizmoAccessory>, clock t: Double, still: Bool) {
        let stage = max(0, min(3, rawStage)), (needleAt, dialColor) = gauge(mood)
        let gx = feet.x, gy = feet.y
        func has(_ accessory: GizmoAccessory) -> Bool { wearing.contains(accessory) }
        func X(_ f: CGFloat) -> CGFloat { gx + f * s }
        func Y(_ f: CGFloat) -> CGFloat { gy - f * s }
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ points: [CGPoint], _ color: Color, _ width: CGFloat) {
            var p = Path(); p.addLines(points)
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func poly(_ points: [CGPoint], _ color: Color) {
            var p = Path(); p.addLines(points); p.closeSubpath()
            context.fill(p, with: .color(color))
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
        }
        func ring(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color, _ width: CGFloat) {
            context.stroke(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                           with: .color(color), lineWidth: width)
        }
        func arc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ from: Double, _ to: Double, _ color: Color, _ width: CGFloat) {
            var p = Path()
            p.addArc(center: pt(x, y), radius: radius, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        func roundedPath(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(r, w / 2, h / 2))
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ fill: Color?,
                 stroke: Color? = nil, width: CGFloat = 1) {
            let p = roundedPath(x, y, w, h, r)
            if let fill { context.fill(p, with: .color(fill)) }
            if let stroke { context.stroke(p, with: .color(stroke), lineWidth: width) }
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, fill: Color? = nil, stroke: Color? = nil, width: CGFloat = 1) {
            let p = Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
            if let fill { context.fill(p, with: .color(fill)) }
            if let stroke { context.stroke(p, with: .color(stroke), lineWidth: width) }
        }
        func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UInt32, _ opacity: Double) {
            let shading = GraphicsContext.Shading.radialGradient(Gradient(colors: [hex(color, opacity), hex(color, 0)]),
                                                                 center: pt(x, y), startRadius: 0, endRadius: radius)
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: shading)
        }
        func fan(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ spin: Double) {
            dot(x, y, radius, hex(visor))
            ring(x, y, radius, hex(blue, 0.8), s * 0.012)
            for blade in 0..<3 {
                let a = spin + Double(blade) * 2.09
                line([pt(x, y), pt(x + CGFloat(cos(a)) * radius * 0.78, y + CGFloat(sin(a)) * radius * 0.78)], hex(blue), s * 0.02)
            }
        }

        let trim = hex([violet, blue, amber, gold][stage])
        let bob = still ? 0 : CGFloat(sin(t * 1.6)) * s * 0.012

        oval(gx, gy, s * 0.26, s * 0.06, fill: Color.black.opacity(0.4))
        // Prime glows.
        if stage >= 3 { glow(gx, Y(0.55), s * 0.75, gold, 0.18) }

        // Behind the body.
        if has(.cape) {
            poly([pt(X(-0.17), Y(0.63)), pt(X(0.17), Y(0.63)), pt(X(0.27), Y(0.1)), pt(X(0.1), Y(0.14)), pt(X(0), Y(0.08)),
                  pt(X(-0.1), Y(0.14)), pt(X(-0.27), Y(0.1))], hex(violet))
            poly([pt(X(-0.17), Y(0.63)), pt(X(0.17), Y(0.63)), pt(X(0.2), Y(0.5)), pt(X(-0.2), Y(0.5))], hex(0x6952B3))
        }
        if has(.jetpack) {
            for side in [-1.0, 1.0] as [CGFloat] {
                box(X(side * 0.23 - 0.06), Y(0.66), s * 0.12, s * 0.3, s * 0.05, hex(0x5A6782), stroke: hex(ink, 0.5))
                box(X(side * 0.23 - 0.04), Y(0.6), s * 0.08, s * 0.04, s * 0.02, hex(amber))
                let flame: CGFloat = 0.1 + (still ? 0 : 0.03 * CGFloat(sin(t * 20 + Double(side))))
                poly([pt(X(side * 0.23 - 0.04), Y(0.36)), pt(X(side * 0.23), Y(0.36 - flame)), pt(X(side * 0.23 + 0.04), Y(0.36))], hex(amber))
                poly([pt(X(side * 0.23 - 0.02), Y(0.36)), pt(X(side * 0.23), Y(0.36 - flame * 0.6)), pt(X(side * 0.23 + 0.02), Y(0.36))], hex(0xFFF2C4))
            }
        }
        if stage >= 2 {
            // Turbo and up: a fan pack, its two fans peeking out past the shoulders like a machine tower's roof fan.
            box(X(-0.29), Y(0.7), s * 0.58, s * 0.2, s * 0.06, hex(pack), stroke: hex(blue, 0.5))
            fan(X(-0.25), Y(0.6), s * 0.065, -t * 7)
            fan(X(0.25), Y(0.6), s * 0.065, t * 7)
        }
        if has(.slayerSword) {
            line([pt(X(0.12), Y(0.4)), pt(X(0.32), Y(1.02))], hex(steel), s * 0.04)
            line([pt(X(0.32), Y(1.02)), pt(X(0.335), Y(1.07))], .white, s * 0.03)
            line([pt(X(0.1), Y(0.5)), pt(X(0.22), Y(0.46))], hex(gold), s * 0.035)
        }

        // Legs; from Mk II, boots with a lit sole.
        line([pt(X(-0.08), Y(0.3)), pt(X(-0.08), Y(0.02))], hex(limb), s * 0.085)
        line([pt(X(0.08), Y(0.3)), pt(X(0.08), Y(0.02))], hex(limb), s * 0.085)
        if stage >= 1 {
            for side in [-1.0, 1.0] as [CGFloat] {
                box(X(side * 0.08 - 0.06), Y(0.07), s * 0.12, s * 0.07, s * 0.03, hex(steel))
                box(X(side * 0.08 - 0.05), Y(0.02), s * 0.1, s * 0.015, s * 0.007, trim)
            }
        }

        // Arms; the right one lifts when it holds something.
        let holding = has(.lantern) || has(.wrench) || has(.magnifyingGlass) || has(.laserPointer)
        let left = pt(X(-0.27), Y(0.36) - bob)
        let right = holding ? pt(X(0.33), Y(0.46) - bob) : pt(X(0.27), Y(0.36) - bob)
        line([pt(X(-0.2), Y(0.56) - bob), left], hex(limb), s * 0.07)
        line([pt(X(0.2), Y(0.56) - bob), right], hex(limb), s * 0.07)
        dot(left.x, left.y, s * 0.04, hex(limb))
        dot(right.x, right.y, s * 0.04, hex(limb))

        // Body.
        let top = Y(0.64) - bob
        box(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1, hex(torso))
        box(X(-0.18), top + s * 0.26, s * 0.36, s * 0.1, s * 0.05, hex(0x101522, 0.08))
        if has(.vest) {
            var clipped = context
            clipped.clip(to: roundedPath(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1))
            for side in [-1.0, 1.0] as [CGFloat] {
                var panel = Path()
                panel.addLines([pt(X(side * 0.2), top), pt(X(side * 0.06), top), pt(X(side * 0.04), top + s * 0.4), pt(X(side * 0.2), top + s * 0.4)])
                panel.closeSubpath()
                clipped.fill(panel, with: .color(hex(vest)))
                var stripe = Path()
                stripe.addLines([pt(X(side * 0.18), top + s * 0.24), pt(X(side * 0.05), top + s * 0.24)])
                clipped.stroke(stripe, with: .color(hex(plate)), style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round))
            }
        }
        if stage >= 1 {
            // Mk II and up: shoulder caps, and load bars on the chest like a machine tower's, filling with the mood.
            box(X(-0.25), top + s * 0.02, s * 0.12, s * 0.07, s * 0.035, hex(steel))
            box(X(0.13), top + s * 0.02, s * 0.12, s * 0.07, s * 0.035, hex(steel))
            box(X(-0.1), top + s * 0.1, s * 0.2, s * 0.16, s * 0.03, hex(visor))
            let barColors = [violet, violet, blue, amber]
            for bar in 0..<4 {
                let lit = (Double(bar) + 0.5) / 4 <= needleAt + 0.15
                box(X(-0.075) + CGFloat(bar) * s * 0.042, top + s * 0.13, s * 0.03, s * 0.1, s * 0.01,
                    lit ? hex(barColors[bar]) : Color.white.opacity(0.08))
            }
        } else {
            dot(gx, Y(0.47) - bob, s * 0.05, trim)
        }
        if stage >= 3 { box(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1, nil, stroke: hex(gold), width: s * 0.018) }
        if has(.scarf) {
            box(X(-0.2), top - s * 0.02, s * 0.4, s * 0.075, s * 0.035, hex(red))
            poly([pt(X(0.08), top + s * 0.04), pt(X(0.17), top + s * 0.04), pt(X(0.24), top + s * 0.2), pt(X(0.15), top + s * 0.22)], hex(red))
            line([pt(X(0.16), top + s * 0.09), pt(X(0.2), top + s * 0.18)], .white, s * 0.012)
        }

        // Head.
        let head = Y(1) - bob
        box(X(-0.25), head, s * 0.5, s * 0.36, s * 0.13, hex(plate))
        box(X(-0.25), head + s * 0.25, s * 0.5, s * 0.11, s * 0.06, hex(0x101522, 0.07))
        if stage >= 3 { box(X(-0.25), head, s * 0.5, s * 0.36, s * 0.13, nil, stroke: hex(gold), width: s * 0.018) }
        if stage >= 2 {
            // Turbo and up: ear vents.
            for side in [-1.0, 1.0] as [CGFloat] {
                box(X(side * 0.27 - 0.03), head + s * 0.1, s * 0.06, s * 0.16, s * 0.03, hex(steel))
                for slit in 0..<3 {
                    let y = head + s * (0.14 + CGFloat(slit) * 0.04)
                    line([pt(X(side * 0.27 - 0.012), y), pt(X(side * 0.27 + 0.012), y)], trim, s * 0.012)
                }
            }
        }
        // The visor is a gauge: the dial takes the mood's colour and the needle points at how busy today is.
        box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, hex(visor))
        if stage >= 2 {
            box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, nil,
                stroke: hex([violet, blue, amber, gold][stage], 0.8), width: s * 0.012)
        }
        let dialX = gx, dialY = head + s * 0.25, radius = s * 0.12
        arc(dialX, dialY, radius, .pi, .pi * 2, hex(dialColor), s * 0.035)
        if stage >= 3 { arc(dialX, dialY, radius * 0.62, .pi, .pi * 2, hex(gold, 0.8), s * 0.015) }
        for tick in 0...4 {
            let a = Double.pi + Double(tick) / 4 * .pi
            let c = CGFloat(cos(a)), n = CGFloat(sin(a))
            line([pt(dialX + c * radius * 0.78, dialY + n * radius * 0.78), pt(dialX + c * radius * 0.66, dialY + n * radius * 0.66)],
                 hex(ink, 0.35), s * 0.01)
        }
        let needle = Double.pi * (1 + needleAt) + (still ? 0 : sin(t * 1.1) * 0.06)
        line([pt(dialX, dialY), pt(dialX + CGFloat(cos(needle)) * s * 0.1, dialY + CGFloat(sin(needle)) * s * 0.1)], hex(amber), s * 0.035)
        dot(dialX, dialY, s * 0.025, hex(amber))
        // A quick blink every few seconds dims the visor.
        if !still && t.truncatingRemainder(dividingBy: 4.3) < 0.14 {
            box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, hex(visor, 0.85))
        }
        line([pt(X(-0.14), head + s * 0.11), pt(X(-0.06), head + s * 0.11)], Color.white.opacity(0.18), s * 0.018)
        if has(.monocle) {
            dot(X(0.09), head + s * 0.2, s * 0.08, hex(gold, 0.12))
            ring(X(0.09), head + s * 0.2, s * 0.085, hex(gold), s * 0.022)
            var chain = Path()
            chain.move(to: pt(X(0.17), head + s * 0.24))
            chain.addQuadCurve(to: pt(X(0.16), Y(0.5) - bob), control: pt(X(0.26), head + s * 0.4))
            context.stroke(chain, with: .color(hex(gold)), lineWidth: s * 0.01)
        }

        // Antenna, its light gold at Prime; the Leaf Sprout grows in its place.
        let tip = head - s * 0.15, bulb = stage >= 3 ? gold : green
        if has(.leafSprout) {
            var stem = Path()
            stem.move(to: pt(gx, head))
            stem.addQuadCurve(to: pt(gx + s * 0.01, tip + s * 0.02), control: pt(gx - s * 0.03, head - s * 0.08))
            context.stroke(stem, with: .color(hex(0x3FB950)), style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round))
            for (x, y, angle, rx, ry, color) in [(X(0.07), head - s * 0.1, -0.5, s * 0.07, s * 0.03, green),
                                                 (X(-0.06), head - s * 0.07, 0.5, s * 0.055, s * 0.025, UInt32(0x3FB950))] {
                var leaf = context
                leaf.translateBy(x: x, y: y)
                leaf.rotate(by: .radians(angle))
                leaf.fill(Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)), with: .color(hex(color)))
            }
            glow(X(0.01), tip, s * 0.18, green, 0.45)
            dot(X(0.01), tip, s * 0.04, hex(green))
        } else {
            line([pt(gx, head), pt(gx, head - s * 0.13)], hex(limb), s * 0.04)
            glow(gx, tip, s * 0.22, bulb, 0.5)
            dot(gx, tip, s * 0.045, hex(bulb))
        }
        if stage >= 2 && !has(.spareAntenna) {
            // Turbo and up: a second, short whip.
            line([pt(X(0.14), head + s * 0.02), pt(X(0.2), head - s * 0.07)], hex(limb), s * 0.025)
            dot(X(0.2), head - s * 0.075, s * 0.025, hex(blue))
        }
        if has(.spareAntenna) {
            line([pt(X(-0.14), head + s * 0.02), pt(X(-0.24), head - s * 0.12)], hex(limb), s * 0.03)
            glow(X(-0.245), head - s * 0.13, s * 0.12, blue, 0.5)
            dot(X(-0.245), head - s * 0.13, s * 0.035, hex(blue))
        }

        if has(.headphones) {
            arc(gx, head + s * 0.2, s * 0.3, .pi * 1.1, .pi * 1.9, hex(violet), s * 0.035)
            box(X(-0.31), head + s * 0.1, s * 0.1, s * 0.17, s * 0.045, hex(violet))
            box(X(0.21), head + s * 0.1, s * 0.1, s * 0.17, s * 0.045, hex(violet))
            dot(X(-0.26), head + s * 0.185, s * 0.02, hex(pink))
            dot(X(0.26), head + s * 0.185, s * 0.02, hex(pink))
        }
        if has(.hardHat) {
            var dome = Path()
            dome.addArc(center: pt(gx, head + s * 0.02), radius: s * 0.2, startAngle: .radians(.pi), endAngle: .radians(.pi * 2), clockwise: false)
            dome.closeSubpath()
            context.fill(dome, with: .color(hex(amber)))
            box(X(-0.28), head - s * 0.005, s * 0.56, s * 0.05, s * 0.025, hex(amber))
            line([pt(gx, head - s * 0.17), pt(gx, head - s * 0.01)], hex(0xE59A3F), s * 0.03)
            box(X(-0.06), head - s * 0.1, s * 0.12, s * 0.07, s * 0.02, hex(pack))
            glow(gx, head - s * 0.065, s * 0.12, 0xFFF2C4, 0.55)
            dot(gx, head - s * 0.065, s * 0.025, hex(0xFFF8DD))
        }
        if has(.crown) {
            let rim = head + s * 0.01
            poly([pt(X(-0.15), rim), pt(X(-0.15), rim - s * 0.12), pt(X(-0.075), rim - s * 0.05), pt(X(0), rim - s * 0.15),
                  pt(X(0.075), rim - s * 0.05), pt(X(0.15), rim - s * 0.12), pt(X(0.15), rim)], hex(gold))
            dot(gx, rim - s * 0.05, s * 0.022, hex(pink))
            dot(X(-0.1), rim - s * 0.035, s * 0.016, hex(blue))
            dot(X(0.1), rim - s * 0.035, s * 0.016, hex(green))
        }
        if has(.wizardHat) {
            poly([pt(X(-0.2), head + s * 0.03), pt(X(0.06), head - s * 0.42), pt(X(0.2), head + s * 0.03)], hex(violet))
            box(X(-0.29), head, s * 0.58, s * 0.055, s * 0.027, hex(0x6952B3))
            dot(X(-0.02), head - s * 0.12, s * 0.018, hex(gold))
            dot(X(0.05), head - s * 0.24, s * 0.014, hex(gold))
            dot(X(0.08), head - s * 0.06, s * 0.012, hex(gold))
        }
        if has(.halo) || has(.secondHalo) {
            let halo = head - s * 0.24
            glow(gx, halo, s * 0.24, gold, 0.18)
            oval(gx, halo, s * 0.2, s * 0.045, stroke: hex(gold), width: s * 0.025)
            if has(.secondHalo) { oval(gx, halo - s * 0.07, s * 0.26, s * 0.055, stroke: hex(gold, 0.7), width: s * 0.018) }
        }

        // In its hand.
        if has(.lantern) {
            line([right, pt(right.x, right.y + s * 0.05)], hex(0x8592AE), s * 0.012)
            glow(right.x, right.y + s * 0.12, s * 0.2, amber, 0.45)
            box(right.x - s * 0.05, right.y + s * 0.05, s * 0.1, s * 0.13, s * 0.025, hex(0xFFE3A3), stroke: hex(0x8592AE), width: s * 0.014)
            box(right.x - s * 0.055, right.y + s * 0.04, s * 0.11, s * 0.02, s * 0.01, hex(0x8592AE))
        }
        if has(.wrench) {
            line([pt(right.x - s * 0.02, right.y + s * 0.06), pt(right.x + s * 0.06, right.y - s * 0.18)], hex(steel), s * 0.035)
            arc(right.x + s * 0.07, right.y - s * 0.21, s * 0.045, 0.3 * .pi, 1.6 * .pi, hex(steel), s * 0.03)
        }
        // The Investigator's: a handle up from the hand and a round lens, catching the light.
        if has(.magnifyingGlass) {
            line([pt(right.x - s * 0.01, right.y + s * 0.04), pt(right.x + s * 0.05, right.y - s * 0.08)], hex(0x8B5E34), s * 0.035)
            let lens = pt(right.x + s * 0.09, right.y - s * 0.16)
            oval(lens.x, lens.y, s * 0.075, s * 0.075, fill: hex(0xBFE6FF, 0.35), stroke: hex(steel), width: s * 0.022)
            oval(lens.x - s * 0.025, lens.y - s * 0.025, s * 0.018, s * 0.012, fill: Color.white.opacity(0.7))
        }
        // The Tour Guide's: a slim pointer held up and out, its tip lit violet.
        if has(.laserPointer) {
            let tip = pt(right.x + s * 0.16, right.y - s * 0.17)
            line([pt(right.x - s * 0.01, right.y + s * 0.03), tip], hex(0x3A4766), s * 0.032)
            line([pt(right.x + s * 0.02, right.y - s * 0.005), pt(right.x + s * 0.05, right.y - s * 0.04)], hex(steel), s * 0.036)
            glow(tip.x, tip.y, s * 0.09, violet, 0.6)
            oval(tip.x, tip.y, s * 0.02, s * 0.02, fill: hex(pink))
        }
    }
}

/// Gizmo's accessories: the ones unlocked can be worn or taken off, one per slot; the rest show what unlocks them.
struct GizmoWardrobe: View {
    @ObservedObject private var gizmo = GizmoStore.shared

    var body: some View {
        let unlocked = Set(gizmo.unlockedAccessories)
        let worn = Set(gizmo.outfit)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Wardrobe", detail: "\(unlocked.count) of \(GizmoAccessory.allCases.count) unlocked · one per slot")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(GizmoAccessory.allCases) { accessory in
                    let owned = unlocked.contains(accessory.rawValue), wearing = worn.contains(accessory)
                    Button { gizmo.toggle(accessory) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: owned ? accessory.symbol : "lock.fill").frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(accessory.rawValue).font(.sized(.callout)).lineLimit(1)
                                Text(owned ? (wearing ? "Wearing" : "In the closet") : accessory.unlockedBy)
                                    .font(.sized(.caption2)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(wearing ? GizmoColors.purple.opacity(0.2) : Color.primary.opacity(0.04)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(owned ? Color.primary : Color.secondary)
                    .disabled(!owned)
                    .help(owned ? (wearing ? "Take off the \(accessory.rawValue)" : "Wear the \(accessory.rawValue)")
                          : "Unlocks at \(accessory.unlockedBy)")
                }
            }
        }
    }
}
