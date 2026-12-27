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
