import SwiftUI

/// 33⅓ devirle dönen plak. Durunca açısını korur.
struct SpinningDisc: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: MediaItem
    /// Parça aralarındaki boşluklar, plağın çalınan bölümünde 0...1.
    var gaps: [Double] = []
    let spinning: Bool
    @State private var angle: Double = 0
    @State private var started: Date?

    var body: some View {
        TimelineView(.animation(paused: started == nil)) { context in
            Disc(item: item, gaps: gaps)
                .rotationEffect(.degrees(angle + turned(until: context.date)))
        }
        .overlay {
            // Işık yansıması odaya aittir, plakla dönmez.
            Circle().fill(AngularGradient(stops: [
                .init(color: .clear, location: 0.05), .init(color: .white.opacity(0.16), location: 0.12),
                .init(color: .clear, location: 0.19), .init(color: .clear, location: 0.55),
                .init(color: .white.opacity(0.16), location: 0.62), .init(color: .clear, location: 0.69),
            ], center: .center))
            .mask { Circle().strokeBorder(lineWidth: 1000).overlay { Circle().scale(0.36).blendMode(.destinationOut) }.compositingGroup() }
        }
        .onChange(of: spinning && !reduceMotion, initial: true) { _, on in
            if on {
                if started == nil { started = Date() }
            } else {
                angle = (angle + turned(until: Date())).truncatingRemainder(dividingBy: 360)
                started = nil
            }
        }
    }

    private func turned(until now: Date) -> Double {
        guard let started else { return 0 }
        return max(0, now.timeIntervalSince(started)) * 200
    }
}

private struct Disc: View {
    let item: MediaItem
    let gaps: [Double]

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                Canvas { context, canvas in
                    let radius = min(canvas.width, canvas.height) / 2
                    let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                    func ring(_ r: Double) -> Path {
                        Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    }
                    context.fill(ring(radius), with: .color(Color(white: 0.07)))
                    for step in 0..<44 {
                        let r = radius * (0.95 - 0.55 * Double(step) / 43)
                        context.stroke(ring(r), with: .color(.white.opacity(step % 3 == 0 ? 0.09 : 0.045)), lineWidth: 0.6)
                    }
                    for gap in gaps {
                        context.stroke(ring(radius * (0.95 - 0.55 * gap)), with: .color(Color(white: 0.02)), lineWidth: max(1.5, radius * 0.014))
                    }
                    context.stroke(ring(radius * 0.99), with: .color(.white.opacity(0.14)), lineWidth: 1)
                }
                Artwork(item: item, radius: size).frame(width: size * 0.35, height: size * 0.35)
                    .overlay { Circle().stroke(.black.opacity(0.5), lineWidth: 1) }
                Circle().fill(Color(white: 0.85)).frame(width: size * 0.022, height: size * 0.022)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .drawingGroup()
        .accessibilityHidden(true)
    }
}

struct Turntable: View {
    @Environment(Player.self) private var player
    let item: MediaItem

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.05, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { RoundedRectangle(cornerRadius: s * 0.05, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1) }
                Circle().fill(Color(white: 0.52)).frame(width: s * 0.83, height: s * 0.83)
                    .overlay { Circle().strokeBorder(Color(white: 0.75), style: StrokeStyle(lineWidth: s * 0.008, dash: [s * 0.008, s * 0.008])) }
                    .shadow(color: .black.opacity(0.5), radius: s * 0.02, y: s * 0.012)
                    .position(x: s * 0.44, y: s * 0.5)
                SpinningDisc(item: item, gaps: player.recordGaps, spinning: player.isPlaying)
                    .frame(width: s * 0.8, height: s * 0.8)
                    .position(x: s * 0.44, y: s * 0.5)
                Button { player.toggle() } label: {
                    Circle().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                        .overlay { Image(systemName: player.isPlaying ? "stop.fill" : "play.fill").font(.system(size: s * 0.03)).foregroundStyle(.black) }
                        .frame(width: s * 0.09, height: s * 0.09)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pikabı durdur" : "Pikabı başlat")
                .position(x: s * 0.9, y: s * 0.9)
                Tonearm(size: s)
            }
            .frame(width: s, height: s)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// İğne kolu: dururken yerinde, çalarken plağın dışından içine doğru ilerler.
private struct Tonearm: View {
    @Environment(Player.self) private var player
    let size: CGFloat
    private static let pivot = UnitPoint(x: 0.9, y: 0.16)
    private static let length = 0.56

    /// Kol düz aşağı bakarken 0 derece; iğne ucu plak merkezine `radius` uzaklığa gelsin.
    private static func angle(radius: Double) -> Double {
        let dx = pivot.x - 0.44, dy = 0.5 - pivot.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let toCenter = atan2(dx, dy)
        let offset = acos((distance * distance + length * length - radius * radius) / (2 * distance * length))
        return (toCenter - offset) * 180 / .pi
    }

    private var angle: Double {
        guard player.isPlaying else { return 0 }
        // Disc yarıçapı 0,40; çalınan bölüm bunun %95'inden %40'ına iner.
        return Self.angle(radius: 0.4 * (0.95 - 0.55 * player.recordProgress))
    }

    var body: some View {
        let shift: CGFloat = size * 0.008
        ZStack {
            Circle().fill(Color(white: 0.11))
                .frame(width: size * 0.13, height: size * 0.13)
                .position(point(0.16))
            arm
                .rotationEffect(.degrees(angle), anchor: Self.pivot)
                .shadow(color: .black.opacity(0.45), radius: size * 0.012, x: -shift, y: shift * 2)
                .animation(.easeInOut(duration: 0.9), value: angle)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var arm: some View {
        ZStack {
            part(Color(white: 0.35), width: 0.055, height: 0.06, y: 0.075)
            part(Self.metal, width: 0.016, height: 0.6, y: 0.38)
            part(Color("Brand"), width: 0.036, height: 0.075, y: 0.685)
            Circle().fill(Self.metal)
                .frame(width: size * 0.06, height: size * 0.06)
                .position(point(0.16))
        }
        .frame(width: size, height: size)
    }

    private static let metal = LinearGradient(colors: [Color(white: 0.95), Color(white: 0.6)], startPoint: .leading, endPoint: .trailing)

    private func point(_ y: CGFloat) -> CGPoint { CGPoint(x: size * 0.9, y: size * y) }

    private func part<S: ShapeStyle>(_ style: S, width: CGFloat, height: CGFloat, y: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.008).fill(style)
            .frame(width: size * width, height: size * height)
            .position(point(y))
    }
}

/// Albüm sayfasındaki kapak: plak kabından dışarı çıkar, albüm çalıyorsa döner.
struct Sleeve: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let ids: [UUID]

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            let playing = player.fromAlbum && player.isPlaying && player.currentID.map(ids.contains) == true
            ZStack {
                SpinningDisc(item: item, spinning: playing).frame(width: s * 0.94, height: s * 0.94)
                    .offset(x: playing ? s * 0.34 : s * 0.2)
                    .animation(.easeInOut(duration: 0.6), value: playing)
                Artwork(item: item, radius: 8)
            }
            .offset(x: -s * 0.12)
            .frame(width: s, height: s)
        }
    }
}
