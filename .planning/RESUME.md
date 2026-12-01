# Resume — OWL — AI Launcher

**Paused:** 2026-11-30 · **Reason:** 1.0.8 shipped with Check for Updates and a tip jar
**Phase/Task:** Phase 9 — session control (`--continue` / `--resume`)
**Tree:** clean · **Last commit:** 40bc105 publish.sh: brace $VERSION before an ellipsis

## State
- 1.0.7 and 1.0.8 are live (GitHub, Homebrew, obedworks.com). This Mac runs
  1.0.8, installed by a real Sparkle update from the live feed.
- 1.0.8 adds Sparkle (Check for Updates…, daily check, feed at
  obedworks.com/ai-launcher/appcast.xml) and Leave a Tip… → obedworks.com/tip/
  → https://ko-fi.com/obedworksllc.
- 11 support articles with marked-up screenshots are live at
  obedworks.com/support/owl/; regenerate with `scripts/support-screenshots/`.
- CI runs on `macos-latest` (macos-14 was retired) and passes; ObedFeedback is
  now public so CI can fetch it.

## Next action
1. Session control: add resume/continue options — declare the flags in
   `AITools.swift` (the only place a flag may be declared).
2. After the next release, bump `src/content/apps/owl.md` download fields in
   the website repo (publish.sh doesn't yet).

## Gotchas
- `scripts/support-screenshots/capture.sh` drives the keyboard; run it only
  when Jamison is away. Its front-app check is what keeps keys out of Terminal.
- `publish.sh` now deploys the website at the end — the website repo must be
  on `main` and clean before releasing.
- Don't re-run `./publish.sh` for a version already out; it force-moves the tag.
