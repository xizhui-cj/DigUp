# Inspect results
A search hit should identify the same stored content when opened later.

## Sub-features
Text, numeric ID, file path, per-scope status and errors.

## How to get to it (user POV)
Use search --text --json, show by path or ID and status --json with the same scope.

## Driving it with check.py
Preconditions: --extended and both stores from the index recipe.
- Compare first.txt with --text and show by path. Verify a missing ID and incomplete --in option exit with diagnostics.
- Check that search returns integer segment_id values and segment_ref strings. Open the colliding hits with show main:N and show code:N. Compare path, text, ID and reference with each original hit.
- For that same N, require show N to fail with "ambiguous" on stderr and empty stdout in both text and JSON modes. Verify show --all N returns both matches and show --code N returns just the code. The unique ID for second.txt must still work on its own.
- Check folder and individual file counts, including demo.py under --code. Under --all expect two document segments and one code segment. Select demo.py alone for 0 and 1, first.txt plus demo.py for 1 and 1, and the first folder plus second.txt for 2 and 0.
- Compare the full ordered prefixes for combined keyword searches at limits 1, 2 and 3. With default weights expect second.txt, first.txt, demo.py. With --word-weight 2 all scores tie, so BM25 rank places demo.py between the notes.

## Gotchas
Segment IDs belong to separate SQLite files. Always inspect the returned path. A database size can describe an entire file even with a scope.
