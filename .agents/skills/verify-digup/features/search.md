# Search
The same query should respect the selected collection, scope and result limit.

## Sub-features
Semantic search, keyword mode, folder and file selection, worktree mapping, ranking and strong matches.

## How to get to it (user POV)
Use search or code: syntax. On extended builds use --keyword, --all, --code, --here, -C, --in, --strong and --kind.

## Driving it with check.py
Preconditions: the synthetic stores in the index recipe. Pass --extended for the new options.
- Compare semantic search with keyword mode while pointing the latter at an empty model directory. Ordinary semantic search with that same empty directory must fail.
- Scope to 课程 A with -n 1. Expect first.txt despite a stronger hit in 课程 A2. Test both roots together, a symlink, a single file, current directory, an empty directory and an absent path.
- Verify both stores are represented in combined results and the first hit stays the same at limits 1 and 2. Compute the strong subset independently at half the highest score.
- Check --code --here under a synthetic worktree pointer returns demo.py from its main root.

## Gotchas
The pointer simulates a linked worktree. Empty results for a missing scope prove containment only. The tiny corpus cannot establish ranking quality or latency on a personal library.

## Search service regression

Run the sibling helper from an isolated checkout, with SERVICE set to the absolute path of scripts/service.py and RESPONSE to a new evidence file outside the checkout.

```sh
"${SERVICE:?}" .build/release/digup --models "${MODELS:?}" --out "${RESPONSE:?}"
```

It creates a separate synthetic index, requests a keyword hit and quits. It then reopens the service, requests the preview by ID and compares it to the original text. Require ready events, matching reply IDs, one strong hit, matching preview, clean shutdown and preserved JSON lines.

On macOS, the default scratch parent is the repository's ignored .dev directory. The helper compares a direct query with the service. To probe the /private/tmp versus /tmp alias separately, add --scratch /private/tmp and use a fresh evidence file. Compare against the baseline before assigning a failure to a patch.
