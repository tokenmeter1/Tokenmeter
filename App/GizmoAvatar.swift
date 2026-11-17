import SwiftUI

/// Gizmo: a small gadget with a gauge for a face. Each evolution adds machinery; accessories are drawn in layers.
/// It bobs gently, blinks now and then, and hops when it says something new.
struct GizmoAvatar: View {
    let stage: Int
    let mood: GizmoMood
    var accessories: [GizmoAccessory] = []
    /// Changes when Gizmo says something new, to make it hop.
    var reaction: Date?

    @State private var hop = false

    private let ink = Color(red: 0.07, green: 0.07, blue: 0.12)
    private var body1: Color {
        [Color(red: 0.17, green: 0.18, blue: 0.28), Color(red: 0.15, green: 0.22, blue: 0.30),
         Color(red: 0.20, green: 0.16, blue: 0.30), Color(red: 0.12, green: 0.12, blue: 0.22)][min(stage, 3)]
    }
    private var trim: Color { [GizmoColors.purple, GizmoColors.blue, GizmoColors.gold, GizmoColors.gold][min(stage, 3)] }

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width, geo.size.height) / 132
            TimelineView(.animation(minimumInterval: 1 / 20)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let bob = sin(t * 1.6) * 2
                // A quick blink every few seconds.
                let blinking = t.truncatingRemainder(dividingBy: 4.3) < 0.14
                figure(blinking: blinking)
                    .offset(y: bob + (hop ? -8 : 0))
            }
            .frame(width: 132, height: 132)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .onChange(of: reaction) { _, _ in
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

    private func wears(_ accessory: GizmoAccessory) -> Bool { accessories.contains(accessory) }

    @ViewBuilder
    private func figure(blinking: Bool) -> some View {
        ZStack {
            // Prime glows.
            if stage >= 3 {
                Circle().stroke(GizmoColors.gold.opacity(0.35), lineWidth: 6).frame(width: 128, height: 128).position(x: 66, y: 66)
            }
            if wears(.cape) {
                Path { p in
                    p.move(to: CGPoint(x: 34, y: 40)); p.addLine(to: CGPoint(x: 98, y: 40))
                    p.addLine(to: CGPoint(x: 114, y: 122)); p.addLine(to: CGPoint(x: 18, y: 122)); p.closeSubpath()
                }.fill(Color(red: 0.75, green: 0.15, blue: 0.22))
            }
            if wears(.jetpack) {
                ForEach([30.0, 102.0], id: \.self) { x in
                    RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.55)).frame(width: 14, height: 40).position(x: x, y: 70)
                    Path { p in
                        p.move(to: CGPoint(x: x - 6, y: 90)); p.addLine(to: CGPoint(x: x, y: 108)); p.addLine(to: CGPoint(x: x + 6, y: 90))
                    }.fill(GizmoColors.orange)
                }
            }
            antennas
            if wears(.spareAntenna) {
                Path { p in p.move(to: CGPoint(x: 40, y: 30)); p.addLine(to: CGPoint(x: 30, y: 14)) }
                    .stroke(GizmoColors.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(GizmoColors.blue).frame(width: 9, height: 9).position(x: 29, y: 12)
            }
            // Body.
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(body1)
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(trim, lineWidth: 3))
                .frame(width: 88, height: 80).position(x: 66, y: 66)
            if stage >= 1 {
                // Mk II and up: side vents.
                ForEach([28.0, 104.0], id: \.self) { x in
                    VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(trim.opacity(0.7)).frame(width: 6, height: 2) } }
                        .position(x: x, y: 84)
                }
            }
            if stage >= 2 {
                // Turbo and up: a lightning stripe.
                Path { p in
                    p.move(to: CGPoint(x: 92, y: 92)); p.addLine(to: CGPoint(x: 84, y: 100)); p.addLine(to: CGPoint(x: 90, y: 100))
                    p.addLine(to: CGPoint(x: 82, y: 110))
                }.stroke(GizmoColors.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            face(blinking: blinking)
            if stage >= 3 {
                Diamond().fill(GizmoColors.blue).frame(width: 8, height: 10).position(x: 66, y: 32)
            }
            feet
            if wears(.scarf) {
                Capsule().fill(Color(red: 0.86, green: 0.2, blue: 0.24)).frame(width: 84, height: 9).position(x: 66, y: 101)
                RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.86, green: 0.2, blue: 0.24))
                    .frame(width: 9, height: 20).rotationEffect(.degrees(-18)).position(x: 92, y: 111)
            }
            if wears(.headphones) {
                Path { p in p.addArc(center: CGPoint(x: 66, y: 64), radius: 50, startAngle: .degrees(195), endAngle: .degrees(345), clockwise: false) }
                    .stroke(GizmoColors.purple, lineWidth: 4)
                ForEach([15.0, 117.0], id: \.self) { x in
                    RoundedRectangle(cornerRadius: 6).fill(GizmoColors.purple).frame(width: 14, height: 24).position(x: x, y: 66)
                }
            }
            if wears(.hardHat) {
                Path { p in p.addArc(center: CGPoint(x: 66, y: 32), radius: 22, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false); p.closeSubpath() }
                    .fill(GizmoColors.gold)
                Capsule().fill(GizmoColors.gold).frame(width: 60, height: 6).position(x: 66, y: 32)
            }
            if wears(.wizardHat) {
                Path { p in
                    p.move(to: CGPoint(x: 46, y: 32)); p.addLine(to: CGPoint(x: 66, y: 0)); p.addLine(to: CGPoint(x: 86, y: 32)); p.closeSubpath()
                }.fill(GizmoColors.purple)
                Capsule().fill(GizmoColors.purple).frame(width: 56, height: 6).position(x: 66, y: 32)
                Circle().fill(GizmoColors.gold).frame(width: 5, height: 5).position(x: 66, y: 20)
            }
            if wears(.leafSprout) {
                Path { p in p.move(to: CGPoint(x: 92, y: 30)); p.addLine(to: CGPoint(x: 98, y: 16)) }
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Ellipse().fill(Color.green).frame(width: 14, height: 8).position(x: 104, y: 13)
                Ellipse().fill(Color.green).frame(width: 10, height: 6).position(x: 93, y: 12)
            }
            if wears(.slayerSword) {
                Path { p in p.move(to: CGPoint(x: 104, y: 44)); p.addLine(to: CGPoint(x: 122, y: 14)) }
                    .stroke(Color(white: 0.8), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Path { p in p.move(to: CGPoint(x: 98, y: 38)); p.addLine(to: CGPoint(x: 110, y: 46)) }
                    .stroke(GizmoColors.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if wears(.lantern) {
                Path { p in p.move(to: CGPoint(x: 118, y: 82)); p.addLine(to: CGPoint(x: 118, y: 90)) }
                    .stroke(Color(white: 0.55), lineWidth: 2)
                RoundedRectangle(cornerRadius: 3).fill(GizmoColors.gold)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(white: 0.55), lineWidth: 2))
                    .frame(width: 12, height: 16).position(x: 118, y: 98)
            }
            if wears(.wrench) {
                Path { p in p.move(to: CGPoint(x: 114, y: 108)); p.addLine(to: CGPoint(x: 120, y: 84)) }
                    .stroke(Color(white: 0.8), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Path { p in p.addArc(center: CGPoint(x: 121, y: 80), radius: 5, startAngle: .degrees(36), endAngle: .degrees(252), clockwise: false) }
                    .stroke(Color(white: 0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if wears(.crown) {
                Path { p in
                    p.move(to: CGPoint(x: 50, y: 30)); p.addLine(to: CGPoint(x: 50, y: 16)); p.addLine(to: CGPoint(x: 58, y: 24))
                    p.addLine(to: CGPoint(x: 66, y: 12)); p.addLine(to: CGPoint(x: 74, y: 24)); p.addLine(to: CGPoint(x: 82, y: 16))
                    p.addLine(to: CGPoint(x: 82, y: 30)); p.closeSubpath()
                }.fill(GizmoColors.gold)
            }
            if wears(.halo) || wears(.secondHalo) {
                Ellipse().stroke(GizmoColors.gold, lineWidth: 3).frame(width: 46, height: 10).position(x: 66, y: 6)
                if wears(.secondHalo) {
                    Ellipse().stroke(GizmoColors.gold.opacity(0.7), lineWidth: 2).frame(width: 60, height: 12).position(x: 66, y: 1)
                }
            }
        }
        .frame(width: 132, height: 132)
    }

    private var antennas: some View {
        let count = stage >= 3 ? 3 : stage >= 2 ? 2 : 1
        return ZStack {
            ForEach(0..<count, id: \.self) { i in
                let x = 66 + (CGFloat(i) - CGFloat(count - 1) / 2) * 18
                Path { p in p.move(to: CGPoint(x: x, y: 26)); p.addLine(to: CGPoint(x: x, y: 10)) }
                    .stroke(trim, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(GizmoColors.gold).frame(width: 10, height: 10).position(x: x, y: 8)
            }
        }
    }

    private func face(blinking: Bool) -> some View {
        ZStack {
            Circle().fill(ink)
                .overlay(Circle().stroke(Color(red: 0.24, green: 0.26, blue: 0.4), lineWidth: 2))
                .frame(width: 56, height: 56).position(x: 66, y: 62)
            ForEach([56.0, 76.0], id: \.self) { x in
                Capsule().fill(Color.white.opacity(0.9))
                    .frame(width: 8, height: blinking ? 1.5 : 8)
                    .position(x: x, y: mood == .bored ? 58 : 56)
            }
            if wears(.monocle) {
                Circle().stroke(GizmoColors.gold, lineWidth: 2).frame(width: 16, height: 16).position(x: 76, y: 56)
                Path { p in p.move(to: CGPoint(x: 83, y: 61)); p.addQuadCurve(to: CGPoint(x: 90, y: 84), control: CGPoint(x: 94, y: 70)) }
                    .stroke(GizmoColors.gold, lineWidth: 1)
            }
            // The gauge needle points further right the busier the day.
            Path { p in
                p.move(to: CGPoint(x: 66, y: 74))
                p.addLine(to: CGPoint(x: 66 + 16 * cos(needleAngle), y: 74 - 16 * sin(needleAngle)))
            }.stroke(GizmoColors.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Circle().fill(GizmoColors.orange).frame(width: 7, height: 7).position(x: 66, y: 74)
        }
    }

    private var feet: some View {
        ZStack {
            ForEach([47.0, 85.0], id: \.self) { x in
                if stage >= 1 {
                    Circle().fill(body1).overlay(Circle().stroke(trim, lineWidth: 2)).frame(width: 16, height: 16).position(x: x, y: 114)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(body1)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(trim, lineWidth: 2))
                        .frame(width: 14, height: 14).position(x: x, y: 113)
                }
            }
        }
    }

    private var needleAngle: CGFloat {
        switch mood {
        case .asleep, .bored: return .pi * 0.95
        case .content: return .pi * 0.7
        case .busy: return .pi * 0.5
        case .concerned: return .pi * 0.3
        case .overwhelmed: return .pi * 0.08
        }
    }
}

private struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.midY)); p.closeSubpath()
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
                                Text(accessory.rawValue).font(.callout).lineLimit(1)
                                Text(owned ? (wearing ? "Wearing" : "In the closet") : accessory.unlockedBy)
                                    .font(.caption2).foregroundStyle(.secondary)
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
