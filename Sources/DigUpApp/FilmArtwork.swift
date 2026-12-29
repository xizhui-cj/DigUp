import SwiftUI

/// Each miniature uses the same 204 × 155 drawing space, trimmed to fit one film negative.
struct FilmArtwork: View {
    let kind: ResultGroupKind

    var body: some View {
        Group {
            switch kind {
            case .screenshots: ScreenshotFrame()
            case .code: CodeFrame()
            case .images: Exposure(scene: .flower)
            case .video: VideoFrame()
            case .documents: TextFrame()
            case .audio: AudioFrame()
            }
        }
        .frame(width: 204, height: 155)
        .scaleEffect(0.825)
        .frame(width: 165, height: 128)
        .clipped()
        .accessibilityHidden(true)
    }
}

nonisolated private func color(_ rgb: Int) -> Color {
    Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}

private struct Exposure: View {
    enum Scene: UInt64 {
        case mountains = 38
        case flower, moonlight
    }
    let scene: Scene

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            // Seed by scene to keep every brushstroke stable across redraws.
            var seed = scene.rawValue
            func sample() -> Double {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                return Double(seed >> 32) / 4_294_967_296
            }
            func fill(_ path: Path, _ rgb: Int, _ opacity: Double = 1) {
                ctx.fill(path, with: .color(color(rgb).opacity(opacity)))
            }
            func line(_ path: Path, _ rgb: Int, _ opacity: Double, _ width: Double) {
                ctx.stroke(path, with: .color(color(rgb).opacity(opacity)), lineWidth: width)
            }
            func circle(_ x: Double, _ y: Double, _ radius: Double, _ rgb: Int, _ opacity: Double = 1) {
                fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), rgb,
                    opacity)
            }
            let background = Path(CGRect(origin: .zero, size: size))
            switch scene {

            case .mountains:
                fill(background, 0x9fbbbc)
                for y in 0...120 { fill(Path(CGRect(x: 0, y: y, width: 220, height: 1)), 0xffddad, Double(y) * 0.009) }
                circle(134, 55, 21, 0xfff4ce)
                for k in 0..<7 {
                    var path = Path()
                    path.move(to: .init(x: 0, y: h))
                    var walk = 0.0
                    for x in 0...220 {
                        walk = walk * 0.98 + (sample() - 0.5) * 2.4
                        let n = Double(x)
                        let y =
                            76 + Double(k) * 12 + sin(n * 0.031 + Double(k) * 4) * 18 + cos(n * 0.065 + Double(k)) * 7
                            + walk
                        path.addLine(to: .init(x: n, y: y))
                    }
                    path.addLine(to: .init(x: 220, y: h))
                    path.closeSubpath()
                    fill(path, [0xe4bc8f, 0xc48d63, 0x87655c, 0x645553, 0x42484a, 0x283943, 0x132d34][k])
                }
            case .flower:
                fill(background, 0xe24416)
                let x0 = 104.0
                let y0 = 84.0
                for k in 0..<16 {
                    let theta = Double(k) * Double.pi / 8
                    let length = 48 + sample() * 35
                    for j in -36...36 {
                        let a = theta + Double(j) * 0.005
                        let end = length * sqrt(1 - pow(Double(j) / 37, 2)) * (0.85 + sample() * 0.15)
                        let dx = cos(a) * end
                        let dy = sin(a) * end
                        var p = Path()
                        p.move(to: .init(x: x0, y: y0))
                        p.addQuadCurve(
                            to: .init(x: x0 + dx, y: y0 + dy),
                            control: .init(x: x0 + dx * 0.6 - dy * 0.09, y: y0 + dy * 0.6 + dx * 0.09))
                        line(p, j < 0 ? 0xffb25e : 0xffebaf, 0.4 + sample() * 0.6, 0.65)
                    }
                }
                circle(x0, y0, 16, 0x4d2217)
                for _ in 0..<900 {
                    let t = sample() * 6.283
                    let d = sample() * 18
                    circle(x0 + d * cos(t), y0 + d * sin(t), sample() * 1.1, sample() > 0.4 ? 0x331613 : 0xffad25)
                }
            case .moonlight:
                fill(background, 0x1c3642)
                for y in 0...110 {
                    fill(Path(CGRect(x: 0, y: y, width: 220, height: 1)), 0xb9a57d, pow(Double(y) / 110, 2) * 0.8)
                }
                for _ in 0..<120 { circle(sample() * w, sample() * 90, sample() * 0.75, 0xfff2cf, sample()) }
                circle(51, 46, 24, 0xffebc8)
                fill(Path(CGRect(x: 0, y: 96, width: 220, height: 100)), 0x132c32)
                for _ in 0..<1500 {
                    let y = sample() * 65
                    let x = sample() * w
                    fill(
                        Path(CGRect(x: x, y: 96 + y, width: sample() * 12, height: sample() * 0.9)),
                        abs(x - 51) < sample() * (y * 0.2 + 15) ? 0xffdda0 : 0x678888, sample() * 0.9)
                }
                for k in 0...1 {
                    var p = Path()
                    let x = Double(152 + k * 15)
                    let y = Double(66 - k * 7)
                    p.move(to: .init(x: x - 8, y: y - 2))
                    p.addQuadCurve(to: .init(x: x, y: y + 2), control: .init(x: x - 2, y: y - 3))
                    p.addQuadCurve(to: .init(x: x + 8, y: y - 3), control: .init(x: x + 2, y: y - 3))
                    line(p, 0x17282f, 1, 1)
                }
            }
        }
        .frame(width: 204, height: 155)
        .clipped()
        .overlay(PaperGrain().blendMode(.overlay))
    }
}

private struct VideoFrame: View {
    var body: some View {
        ZStack {
            Exposure(scene: .moonlight)
            Circle().fill(Color.black.opacity(0.43)).frame(width: 41, height: 41)
                .overlay(Circle().stroke(.white.opacity(0.86), lineWidth: 1.2))
                .overlay(Image(systemName: "play.fill").font(.system(size: 16)).offset(x: 1.5))
            VStack(spacing: 7) {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10))
                    Spacer()
                    Text("01:24").font(.system(size: 11, weight: .medium).monospacedDigit())
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9))
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.4)).frame(height: 3)
                    Capsule().fill(.white).frame(width: 63, height: 3)
                    Circle().fill(.white).frame(width: 7, height: 7).offset(x: 59)
                }
            }.padding(12).shadow(radius: 2)
        }.frame(width: 204, height: 155).foregroundStyle(.white)
    }
}
private struct ScreenshotFrame: View {
    var body: some View {
        ZStack {
            Exposure(scene: .mountains)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    ForEach([0xe67252, 0xf2b455, 0x70ae6c], id: \.self) { j in
                        Circle().fill(color(j)).frame(width: 6, height: 6)
                    }
                    Spacer()
                    Image(systemName: "sidebar.right").font(.system(size: 8))
                }.padding(.horizontal, 8).frame(height: 17).background(.black.opacity(0.06))
                HStack(spacing: 9) {
                    Image(systemName: "folder.fill").font(.system(size: 29)).foregroundStyle(color(0x609fbc))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("New folder").font(.system(size: 11, weight: .semibold))
                        Text("Summer trip").font(.system(size: 10)).padding(.horizontal, 4).frame(
                            width: 81, height: 16, alignment: .leading
                        ).background(.white, in: RoundedRectangle(cornerRadius: 3)).overlay(
                            RoundedRectangle(cornerRadius: 3).stroke(color(0x6698b7), lineWidth: 1))
                    }
                }.padding(.horizontal, 12).padding(.top, 9)
                HStack(spacing: 6) {
                    Spacer()
                    Text("Cancel").padding(.horizontal, 7).frame(height: 16).background(
                        .black.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                    Text("Create").padding(.horizontal, 7).frame(height: 16).foregroundStyle(.white).background(
                        color(0x3768a7), in: RoundedRectangle(cornerRadius: 4))
                }.font(.system(size: 9, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 9)
            }.frame(width: 152).background(color(0xf7f4ec), in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(
                color(0x26241f)
            ).shadow(color: .black.opacity(0.28), radius: 8, y: 5)
            Image(systemName: "cursorarrow").font(.system(size: 22, weight: .bold)).foregroundStyle(.black).background(
                Image(systemName: "cursorarrow").font(.system(size: 23, weight: .heavy)).foregroundStyle(.white)
            ).offset(x: 57, y: 42)
        }.frame(width: 204, height: 155)
    }
}

private struct CodeFrame: View {
    private let keyword = color(0xFF947B)
    private let type = color(0x9EDCCB)
    private let method = color(0xFFD38C)
    private let argument = color(0xD7B9F6)

    private func token(_ string: String, _ tint: Color) -> Text {
        Text(verbatim: string).foregroundStyle(tint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach([0xEE866C, 0xEBBC70, 0x83BF99], id: \.self) { value in
                    Circle().fill(color(value)).frame(width: 6, height: 6)
                }
                Spacer()
            }
            .padding(.horizontal, 11)
            .frame(height: 24)
            .overlay(
                Text("Search.swift").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(color(0xCBCEBD))
            )
            .background(color(0x283932))

            VStack(alignment: .leading, spacing: 0) {
                Text("\(token("func", keyword)) \(token("search", method))(")
                Text("  _ files: [\(token("String", type))],")
                Text("  \(token("for", keyword)) term: \(token("String", type))")
                Text(") -> [\(token("String", type))] {")
                Text("  files.\(token("filter", method)) {")
                Text("    \(token("$0", argument)).\(token("contains", method))(term)")
                Text("  }")
                Text("}")
            }
            .font(.system(size: 11.8, weight: .medium, design: .monospaced))
            .foregroundStyle(color(0xF6EDDC))
            .fixedSize()
            .padding(.leading, 14)
            .frame(maxHeight: .infinity)
        }
        .frame(width: 204, height: 155)
        .background(color(0x16241F))
    }
}

private struct AudioFrame: View {
    private let ink = color(0x19292D)
    private let ivory = color(0xF8E2BC)
    private let salmon = color(0xF5906C)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(salmon).frame(width: 26, height: 26)
                    .overlay(
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(ink).offset(x: 1))
                Text("Rain on a window").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ivory)
            }
            Spacer(minLength: 0)
            Canvas { context, size in
                let mid = size.height / 2
                let cursor = size.width * 0.4
                for i in 0..<65 {
                    let t = Double(i) / 64
                    let x = 1.0 + t * (size.width - 2)
                    let peak = { (c: Double, w: Double) in exp(-pow((t - c) / w, 2)) }
                    let envelope =
                        0.14 + 0.65 * peak(0.12, 0.06) + 0.89 * peak(0.30, 0.085)
                        + 0.45 * peak(0.50, 0.05) + 0.79 * peak(0.71, 0.11) + 0.43 * peak(0.88, 0.045)
                    let signal = 0.23 + 0.71 * abs(sin(157 * t) * cos(39 * t))
                    let amplitude = min(mid - 2, 1.4 + mid * envelope * signal)
                    let bar = CGRect(x: x - 0.9, y: mid - amplitude, width: 1.8, height: amplitude * 2)
                    context.fill(Path(roundedRect: bar, cornerRadius: 0.9), with: .color(x < cursor ? salmon : ivory))
                }
                let needle = CGRect(x: cursor - 0.65, y: 2, width: 1.3, height: size.height - 4)
                context.fill(Path(needle), with: .color(salmon))
                let head = CGRect(x: cursor - 2.5, y: 0, width: 5, height: 5)
                context.fill(Path(ellipseIn: head), with: .color(salmon))
            }.frame(height: 72)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text("0:24").foregroundStyle(salmon)
                Capsule().fill(ivory.opacity(0.25)).frame(height: 2)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(salmon).frame(width: proxy.size.width * 0.4)
                        }
                    }
                Text("1:00").foregroundStyle(ivory)
            }.font(.system(size: 10, weight: .medium, design: .monospaced))
        }
        .padding(14)
        .frame(width: 204, height: 155)
        .background(ink)
    }
}

private struct TextFrame: View {
    private let printInk = Color(red: 0.20, green: 0.155, blue: 0.11)
    private let vermilion = Color(red: 0.68, green: 0.19, blue: 0.11)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [color(0xe2cba5), color(0xf6ebd2), color(0xfbf1dc), color(0xefe0bf)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, _ in
                var state: UInt64 = 177
                func next() -> CGFloat {
                    state = state &* 6_364_136_223_846_793_005 &+ 1
                    return CGFloat(state >> 48) / 65536
                }
                var fibers = Path()
                for _ in 0..<3300 {
                    fibers.addEllipse(in: CGRect(x: next() * 204, y: next() * 155, width: 0.35 + next(), height: 0.55))
                }
                context.fill(fibers, with: .color(printInk.opacity(0.075)))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("THE COAST").tracking(1.65)
                    Spacer()
                    Text("Nº  04").tracking(0.8)
                }
                .font(.system(size: 7.4, weight: .bold, design: .serif))
                .foregroundStyle(vermilion)
                Rectangle().fill(vermilion).frame(height: 0.8).padding(.top, 4)
                Text("Field Notes")
                    .font(.custom("Baskerville-Bold", size: 31))
                    .tracking(-1.1)
                    .padding(.top, 5)
                    .padding(.bottom, 4)
                Group {
                    Text("At dawn the fog lifted from the bay.")
                    Text("A line of small, silver birds followed")
                    Text("the tide along the edge of the sand.")
                }
                .font(.custom("Baskerville", size: 11))
                .frame(height: 13.2)
                .fixedSize()
                HStack(spacing: 6) {
                    Rectangle().frame(height: 0.6)
                    Text("✳").font(.system(size: 12))
                    Rectangle().frame(height: 0.6)
                }
                .foregroundStyle(vermilion)
                .padding(.top, 8)
                Text("Beyond the dunes, a footpath wound")
                    .font(.custom("Baskerville", size: 11))
                    .fixedSize()
                    .padding(.top, 5)
            }
            .foregroundStyle(printInk)
            .padding(.horizontal, 17)
            .padding(.top, 13)
        }
        .frame(width: 204, height: 155)
        .clipped()
    }
}
