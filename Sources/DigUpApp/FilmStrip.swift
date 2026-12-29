import SwiftUI

/// Each negative doubles as a shortcut to its search category.
struct FilmStrip: View {
    let selection: ResultGroupKind?
    let showsCode: Bool
    let choose: (ResultGroupKind) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: ResultGroupKind?

    private var kinds: [ResultGroupKind] {
        let all: [ResultGroupKind] = [.screenshots, .code, .images, .video, .documents, .audio]
        return showsCode ? all : all.filter { $0 != .code }
    }

    private var amber: Color { Color(red: 0.902, green: 0.667, blue: 0.412) }

    var body: some View {
        GeometryReader { proxy in
            let width = min(1400, proxy.size.width)
            let height = proxy.size.height
            let scale = height / 180
            let gap = 8 * scale
            let count = CGFloat(kinds.count)
            // A small bleed on each end keeps the tilted film flush with the window.
            let cell = (width - 10 - gap * (count - 1)) / count
            VStack(spacing: 0) {
                perforations(scale: scale)
                HStack(spacing: gap) {
                    ForEach(Array(kinds.enumerated()), id: \.element) { index, kind in
                        frameButton(kind, number: index + 12, width: cell, scale: scale)
                    }
                }
                perforations(scale: scale)
            }
            .frame(width: width + 56, height: height)
            .background(scheme == .dark ? Color(white: 0.05) : Color(red: 0.125, green: 0.122, blue: 0.106))
            .overlay { PaperGrain().allowsHitTesting(false) }
            .rotationEffect(.degrees(-3.5))
            .shadow(color: .black.opacity(0.12), radius: 4, y: 4)
            .position(x: proxy.size.width / 2, y: height / 2)
        }
    }

    private func frameButton(_ kind: ResultGroupKind, number: Int, width: CGFloat, scale: CGFloat) -> some View {
        let selected = selection == kind
        let active = hovered == kind
        let shape = RoundedRectangle(cornerRadius: 2)
        return Button {
            choose(kind)
        } label: {
            VStack(spacing: 0) {
                FilmArtwork(kind: kind)
                    .scaleEffect(x: width / 165, y: scale)
                    .frame(width: width, height: 128 * scale)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(selected ? amber : .white.opacity(active ? 0.8 : 0),
                                           lineWidth: selected ? 3 : 1)
                    }
                    .scaleEffect(active && !reduceMotion ? 1.026 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: active)
                HStack(spacing: 4) {
                    Text("▸  " + String(number))
                    Spacer(minLength: 0)
                    Text(caption(kind)).tracking(1)
                }
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(selected || active ? .white : amber)
                .lineLimit(1)
                .minimumScaleFactor(0.87)
                .padding(.horizontal, width < 150 ? 6 : 12)
                .frame(width: width, height: 18 * scale)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search " + kind.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("Search " + kind.title)
        .onHover { inside in
            if inside { hovered = kind } else if hovered == kind { hovered = nil }
        }
    }

    private func caption(_ kind: ResultGroupKind) -> String {
        switch kind {
        case .screenshots: "SCREENSHOT"
        case .images: "IMAGE"
        case .documents: "DOCUMENT"
        case .code, .audio, .video: kind.title.uppercased()
        }
    }

    private func perforations(scale: CGFloat) -> some View {
        let tint = scheme == .dark ? Color(red: 0.271, green: 0.267, blue: 0.247)
                                   : Color(red: 0.969, green: 0.957, blue: 0.925)
        return Canvas { context, size in
            let pitch = 24 * scale
            let count = Int(size.width / pitch)
            let start = (size.width - CGFloat(count) * pitch) / 2 + 6 * scale
            for i in 0..<count {
                let rect = CGRect(x: start + CGFloat(i) * pitch, y: 4.5 * scale,
                                  width: 12 * scale, height: 8 * scale)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.8 * scale), with: .color(tint))
            }
        }
        .frame(height: 17 * scale)
        .accessibilityHidden(true)
    }
}
