import AppKit
import DigUpKit
import SwiftUI

enum SearchInk {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.93, green: 0.67, blue: 0.49, alpha: 1)
            : NSColor(srgbRed: 0.56, green: 0.25, blue: 0.14, alpha: 1)
    })
    static let secondary = Color.primary.opacity(0.74)
    static let rule = Color.primary.opacity(0.16)
}

/// One small, stable tile keeps the grain still during resizing and hover.
private struct PaperGrain: View {
    private static let tile: NSImage = {
        let size = 128
        let pixels = (0..<(size * size)).map { _ in UInt8.random(in: 0...255) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: [], provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent)
        else { return NSImage() }
        return NSImage(cgImage: image, size: NSSize(width: 64, height: 64))
    }()

    var body: some View {
        Image(nsImage: Self.tile).resizable(resizingMode: .tile)
            .opacity(0.035).accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct SearchHome: View {
    let search: SearchModel
    let model: AppModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 460 || geometry.size.width < 920
            HStack(alignment: .center, spacing: compact ? 40 : 80) {
                VStack(alignment: .leading, spacing: compact ? 16 : 24) {
                    Herbarium()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Describe it.")
                        Text("Dig it up.").italic().foregroundStyle(SearchInk.accent)
                    }
                    .font(.system(size: compact ? 48 : 60, weight: .medium, design: .serif))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    Text(search.isCode ? "Search by name or describe what the code does."
                         : "Search by what you saw, heard, or read. No filename needed.")
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(SearchInk.secondary)
                        .frame(maxWidth: 284, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: compact ? 284 : 336, alignment: .leading)

                VStack(alignment: .leading, spacing: 0) {
                    Text("Try a search")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SearchInk.secondary)
                        .padding(.bottom, 12)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(examples, id: \.text) { example in
                        Rectangle().fill(SearchInk.rule).frame(height: 1)
                        ExampleRow(text: example.text, kind: example.kind, height: compact ? 44 : 52) {
                            search.query = example.text
                            search.focusField()
                        }
                    }
                    Rectangle().fill(SearchInk.rule).frame(height: 1)
                }
                .frame(maxWidth: 400)
            }
            .padding(.horizontal, compact ? 48 : 64)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background { if contrast == .standard { PaperGrain() } }
        .contentShape(Rectangle())
        .onTapGesture { search.focusField() }
    }

    private var examples: [(text: String, kind: ResultGroupKind)] {
        let kinds = search.filter.map { [$0] } ?? (ResultGroupKind.files + (model.hasCode ? [.code] : []))
        return kinds.flatMap { kind -> [(String, ResultGroupKind)] in
            let prompts: [String] = switch kind {
            case .screenshots: ["A screenshot of an error", "A map with directions", "A chat about dinner", "A flight confirmation"]
            case .images: ["Handwritten notes", "A red bicycle", "Mountains at dusk", "A whiteboard diagram"]
            case .documents: ["Slides about the budget", "A hardware store receipt", "Meeting notes", "A rental agreement"]
            case .video: ["A dog on the beach", "A train pulling in", "Waves breaking on rocks", "A birthday party"]
            case .audio: ["Someone laughing", "Rain on a window", "A piano solo", "An interview"]
            case .code: ["Where settings are saved", "Retry with backoff", "Parse a date", "Load an image"]
            }
            return prompts.prefix(search.filter == nil ? 1 : prompts.count).map {
                (kind == .code && search.filter == nil ? "code: " + $0.lowercased() : $0, kind)
            }
        }
    }
}

private struct ExampleRow: View {
    let text: String
    let kind: ResultGroupKind
    let height: CGFloat
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: kind.symbol).font(.system(size: 13)).frame(width: 20)
                    .foregroundStyle(SearchInk.accent)
                Text(text).font(.system(size: 16))
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.left").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovering ? SearchInk.accent : SearchInk.secondary)
                    .offset(x: hovering && !reduceMotion ? -2 : 0, y: hovering && !reduceMotion ? -2 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: height)
            .background(SearchInk.accent.opacity(hovering ? 0.09 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search for \(text)")
        .help("Search for “\(text)”")
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }
}
