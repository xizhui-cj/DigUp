# Inspect results
A search hit should identify the same stored content when opened later.

## Sub-features
Text, numeric ID, file path, per-scope status and errors.

## How to get to it (user POV)
Use search --text --json, show by path or ID and status --json with the same scope.

## Driving it with check.py
Preconditions: --extended and both stores from the index recipe.
- Compare first.txt with --text and show by path. Verify a missing ID and incomplete --in option exit with diagnostics.
- Take a code hit and compare path, segment ID and text with show, with and without --code. A bare ID returning a different file fails the documented handoff. Capture both responses.
- Expect one content segment for the first note and for its containing folder. Check combined status reports two document segments and one code segment.

## Gotchas
Segment IDs belong to separate SQLite files. Always inspect the returned path. A database size can describe an entire file even with a scope.
