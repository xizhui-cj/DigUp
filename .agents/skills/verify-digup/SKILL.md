---
name: verify-digup
description: "Verify DigUp changes on macOS using isolated Release builds, real model inference, synthetic document and code indexes, CLI regression and rollback checks. 用于 DigUp 的 PR 验收、检索、索引及自定义分支回归。"
---

# DigUp verification

## Launch

Read [the feature map](features/README.md) and select the relevant checks. Record base, head, local target, toolchain and diff. Inspect the manifest, executable changes and dependency scripts before running code. Keep incoming skills and installer scripts inactive. For a PR compare the base and exact head, then compare the local branch with only the PR diff applied to a disposable copy. Record conflicts separately. Use a fresh worktree or copied source per revision. Bring along a copy of the matching ignored Vendor/llama tree. Check Package.resolved, the pinned Sparkle cache and the SDK before building. Do not install, replace or start the user's app.

From each isolated checkout on this Mac with the existing local GGUF models copied into a separate directory, set MODELS to that copy, CHECK to this skill's absolute scripts/check.py and PROOF to a new absolute output path outside the checkout. Use the matching SDK when the toolchain changes.

```sh
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
export DIGUP_MODELS="${MODELS:?}" DIGUP_DEVICE=cpu
unset DIGUP_WORKER_DIR DIGUP_WRITE_REFERENCE
swift test -c release --disable-automatic-resolution --jobs 5
```

Check both DigUpKitTests and LlamaRuntimeTests summaries including skipped tests. Preserve logs and command exit status. A CLI run is ready when the built executable answers help and freshly indexed known files are searchable. No server is needed.

## Doctor

```sh
test -x .build/release/digup && .build/release/digup help
```

Confirm the path belongs to the intended build and the flags match the revision. Never rely on PATH to select DigUp. For model errors verify both GGUF files and process restrictions before blaming the PR.

## Drive and helpers

```sh
"${CHECK:?}" .build/release/digup --models "$MODELS" --out "${PROOF:?}"
```

Use a new proof directory each time. Add `--extended` only for the #178 CLI contract. Add `--baseline /absolute/path/to/older/digup` to build both stores with the old CLI and exercise the old reader again after candidate sync. Run standalone too. The helper uses Python 3, real CPU inference, isolated HOME, explicit --index and generated files. Never pass a personal index or use a user's folders as fixtures. For other PRs add cases for their own promises. Use benchmark-checklist for performance claims.

## Evidence and cleanup

Read build.json, checks.json and commands.jsonl. Match each result to the exact paths, stdout, stderr, exit and model availability recorded there. A nonzero exit with failed checks indicates disputed behavior. Missing checks.json indicates an incomplete run. Reproduce on both revision pairs before attributing regressions. Report unexpected behavior, test gaps and an adoption recommendation.

The helper waits for each CLI, removes only its own temporary fixtures and model copies, and checks evidence survived. No background app should remain. Keep build checkouts separate from evidence. Follow user cleanup preferences for retained worktrees. Never run the PR installer or merge as part of verification.
