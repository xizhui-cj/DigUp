import AppKit
import SwiftUI

final class ActivityWindowController: NSObject, NSWindowDelegate {
    private unowned let app: AppController
    private var window: NSWindow?

    init(app: AppController) { self.app = app }

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: ActivityView(model: app.model, engine: app.engine))
            let window = NSWindow(contentViewController: controller)
            window.title = "Index Activity"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 520, height: 520))
            window.minSize = NSSize(width: 420, height: 360)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        if let window { app.present(window) }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        app.windowClosed()
    }
}

private struct ActivityView: View {
    let model: AppModel
    let engine: Engine

    private var status: EngineStatus { model.status }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Index Activity").font(.title2.bold())
                Spacer()
                Button(status.paused ? "Resume" : "Pause") { engine.setPaused(!status.paused) }
            }
            Text(stage).font(.headline)
            if let progress = progress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                Text(progressCaption(progress))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(waitReasons, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            HStack {
                metric("Waiting", status.pending + status.code.pending)
                metric("Partial", status.unfinished)
                metric("Completed", max(0, status.searchable - status.unfinished) + status.code.searchable)
                metric("Failed", status.failed + status.code.failed)
            }
            Divider()
            Text("Current stages").font(.headline)
            if status.pipeline.stages.isEmpty {
                Text("No file is being processed").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(status.pipeline.stages.keys.sorted(), id: \.self) { name in
                            ForEach((status.pipeline.stages[name] ?? []).sorted(), id: \.self) { path in
                                Text("\(name == "reading" ? "Reading" : "Embedding") · \((path as NSString).lastPathComponent)")
                                    .lineLimit(1).help(path)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            }
            Divider()
            Text("Recently seen files").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if status.pipeline.recent.isEmpty { Text("No files processed in this session").foregroundStyle(.secondary) }
                    ForEach(status.pipeline.recent) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text((entry.path as NSString).lastPathComponent).lineLimit(1)
                                if !entry.detail.isEmpty {
                                    Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer()
                            Text(stateLabel(entry.state)).foregroundStyle(.secondary)
                            Text(entry.date, style: .time).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12))
                        .help(entry.path)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Shows up to 50 recent file changes; see folder details for exclusions.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(minWidth: 380, minHeight: 320, alignment: .topLeading)
    }

    private func stateLabel(_ state: String) -> String {
        switch state {
        case "detected": "Change detected"
        case "queued": "Queued"
        case "reading": "Reading"
        case "embedding": "Indexing"
        case "done": "Searchable"
        case "partial": "Partly searchable"
        case "skipped": "Skipped"
        case "failed": "Failed"
        default: state
        }
    }

    private func metric(_ title: String, _ count: Int) -> some View {
        VStack(alignment: .leading) {
            Text(count.formatted()).font(.title3.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progressCaption(_ progress: EngineStatus.Progress) -> String {
        if case .finishing = status.activity {
            return "\(progress.done.formatted()) of \(progress.total.formatted()) pages and chunks"
        }
        return "\(progress.done.formatted()) of \(progress.total.formatted()) files this pass"
    }

    private var progress: EngineStatus.Progress? {
        switch status.activity {
        case .indexing(let done, let total), .finishing(let done, let total, _):
            return .init(done: done, total: total)
        default: return status.code.indexing
        }
    }

    private var stage: String {
        if status.paused { return "Paused" }
        if status.heldUntil != nil { return "Waiting for indexing hours" }
        if status.waitingForModel && status.pipeline.stages.isEmpty { return "Waiting for model" }
        switch status.activity {
        case .starting: return "Starting"
        case .syncing: return "Checking folders"
        case .indexing: return "Indexing files"
        case .finishing: return "Finishing long files · pages and chunks"
        case .failed(let reason): return "Stopped · \(reason)"
        case .idle: return status.code.indexing != nil ? "Indexing code" : "Idle"
        }
    }

    private var waitReasons: [String] {
        var reasons: [String] = []
        if status.paused { reasons.append("Paused by you") }
        if let until = status.heldUntil { reasons.append("Outside indexing hours · resumes \(until.formatted(date: .omitted, time: .shortened))") }
        if let reason = status.waitingFor { reasons.append("Background work waits · \(reason)") }
        if status.waitingForModel || !model.download.isReady { reasons.append("Waiting for the model") }
        if let until = status.codeQuietUntil { reasons.append("Waiting for code changes to settle · \(until.formatted(date: .omitted, time: .shortened))") }
        return reasons
    }
}
