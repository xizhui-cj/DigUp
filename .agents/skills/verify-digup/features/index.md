# Index and sync
A user adds notes and code, then renames or removes files.

## Sub-features
Document sync, separate code store, rename, removal and rollback.

## How to get to it (user POV)
Use the developer CLI index command for a folder, adding --code for a repository.

## Driving it with check.py
Preconditions: a Release CLI, both GGUF files and fresh scratch paths.
- Index one note, add a second and repeat. Search for moonquartz and require exactly the two paths. Index demo.py separately and confirm code: moonquartz finds only that file.
- Rename second.txt and remove first.txt inside the fixture. After sync require only renamed.txt in the document results.
- Supply --baseline for a cross-version run. Reopen both stores with the original CLI and check the renamed note and the unchanged code.

## Gotchas
Never give index a real database. Sync can remove entries outside the selected roots. This small fixture verifies final visible state, not watcher efficiency or full migration coverage.

## Partial sync (#114)

Use an isolated build of the verify/pr114-local-sync branch. First run the Release suite. VerifyPartialSyncTests compares independent full and partial stores after moves, stale events, project markers and dataset thresholds. ScopeEdge114Tests and HiddenAncestorTests require matching behavior for Finder-hidden directories and project markers. OmissionSnapshotTests covers overlapping selections, cache markers and subtree replacement. On the original upstream PR, omit the comparison of FileRecord.detail, which was added later.

In a new proof directory use a disposable model copy and an absolute path to this skill's scripts directory. The Python helper uses a private HOME, TMPDIR and --index, creates its own demo Git repo and compares SQLite rows between commands.

```sh
"$RUNNER/partial.py" .build/release/digup --models "$MODELS" --out "$PROOF/sync.log" --check-omissions
DIGUP_BENCH_114=1 swift test -c release --skip-build --filter Sync114Benchmark
```

The omission flag requires the custom protocol. Omit it when running the unmodified upstream version. Require idle after every request and a successful shutdown. Compare the main sync events' left_out and omission_groups for B at startup, after A-only sync and after plain sync. Report lost statistics separately from file integrity. For the benchmark require 16 BENCH114 rows and one passed benchmark. Each arm must reconcile one change and retain 7,000 rows. Report warm metadata sync time only. The service probe sends commands directly and cannot establish which paths the OS actually reports.

### macOS file event probe

From the checkout, compile the real watcher with the isolated driver. Run outside a sandbox that blocks FSEvents. The driver uses a private temporary folder and normalizes its physical root spelling before comparing paths, including after deletion.

```sh
swiftc Sources/DigUpApp/FolderWatcher.swift "$RUNNER/watcher/main.swift" -o "$PROOF/watch"
"$PROOF/watch" > "$PROOF/watch.log"
```

Require all 13 events to pass including Xcode project creation and deletion and a full rescan on root rename. This checks event delivery. Run the Swift suite and helper checks separately to verify filtering and reconciliation.
