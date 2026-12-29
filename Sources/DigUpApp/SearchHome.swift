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
struct PaperGrain: View {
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

/// The window keeps the same NSTextField while the first keystroke moves it into the toolbar.
struct SearchHome: View {
    let search: SearchModel
    let showsCode: Bool
    let compact: Bool

    var body: some View {
        VStack(spacing: 0) {
            FilmStrip(selection: search.filter, showsCode: showsCode) { kind in
                search.filter = search.filter == kind ? nil : kind
                search.focusField()
            }
            .frame(height: compact ? 152 : 180)
            .padding(.top, compact ? 88 : 108)

            HStack(spacing: 10) {
                Text("Find what you")
                Text("remember.").italic().foregroundStyle(SearchInk.accent)
            }
            .font(.custom("Baskerville", size: compact ? 44 : 56))
            .tracking(-1.8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, compact ? 48 : 91)
            .padding(.bottom, compact ? 12 : 22)
        }
    }
}

struct HomeExamples: View {
    let search: SearchModel
    let showsCode: Bool

    private var prompts: [String] {
        switch search.filter {
        case .screenshots: ["A new folder dialog", "A map with directions", "A flight confirmation"]
        case .images: ["A flower in bloom", "Handwritten notes", "Mountains at dusk"]
        case .documents: ["Field notes", "Slides about the budget", "A rental agreement"]
        case .video: ["Moonlight on water", "A train pulling in", "A dog on the beach"]
        case .audio: ["Rain on a window", "A piano solo", "Someone laughing"]
        case .code: ["Code that filters files", "Retry with backoff", "Parse a date"]
        case nil: [showsCode ? "Code that filters files" : "A flower in bloom", "Moonlight on water", "Rain on a window"]
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            Text("Try").foregroundStyle(SearchInk.secondary)
            ForEach(prompts, id: \.self) { prompt in
                Button {
                    if search.filter == nil, showsCode, prompt == prompts.first { search.filter = .code }
                    search.query = prompt
                    search.focusField()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.left").font(.system(size: 10)).foregroundStyle(SearchInk.accent)
                        Text(prompt)
                    }
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Search for “\(prompt)”")
            }
        }
        .font(.system(size: 13))
    }
}
