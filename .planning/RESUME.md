# Resume — OWL — AI Launcher

**Paused:** 2026-12-01 · **Reason:** Remove from Sidebar added (unreleased)
**Phase/Task:** Phase 9 — session control (`--continue` / `--resume`)
**Tree:** clean · **Last commit:** 554255e Remove from Sidebar: drop a project even when its folder is gone

## State
- 1.0.8 is live (GitHub, Homebrew, obedworks.com) with Sparkle updates and a tip link.
- New since 1.0.8, unreleased: right-click a project → Remove from Sidebar.
  Works when the folder is gone (setup sheet can't show missing folders).
  Clears section, favorite, alias and last-used; Reveal in Finder is
  disabled for missing folders. Built, not yet tried in the running app.
- No open reports in REPORTS.md.

## Next action
1. Try Remove from Sidebar on one of the stale projects in the running app.
2. Session control: add resume/continue options — declare the flags in
   `Sources/ClaudeLauncher/AITools.swift` (the only place a flag may be declared).
3. After the next release, bump `src/content/apps/owl.md` download fields in
   the website repo (publish.sh doesn't yet).

## Gotchas
- `scripts/support-screenshots/capture.sh` drives the keyboard; run it only
  when Jamison is away.
- `publish.sh` deploys the website at the end — website repo must be on `main`
  and clean before releasing.
- Don't re-run `./publish.sh` for a version already out; it force-moves the tag.
