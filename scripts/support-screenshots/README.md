# Support-article screenshots

Takes the marked-up screenshots used in the OWL — AI Launcher support articles
on obedworks.com (`llc/website/src/content/docs/owl/`).

1. **Capture:** `./capture.sh <raw-dir>`
   Builds the Debug app, wraps it in a temporary `.app`, and runs it against
   the made-up library from `make-demo.py` (`OWL_DEMO_HOME`, `OWL_DEMO_DIR`).
   Your real library in `~/Library/Application Support/ClaudeLauncher` is never
   read or written. Takes about a minute and drives the mouse and keyboard, so
   leave the Mac alone while it runs. Needs Accessibility and Screen Recording
   permission for the terminal.

   Every click and key press first checks the demo app is frontmost and stops
   the script if it can't be. An earlier version typed into whatever was in
   front, and its Escape presses cancelled the Claude Code session in the
   terminal running it.

2. **Mark up:** `python3 annotate.py figures.json <raw-dir> <site>/src/content/docs/owl/images`
   Each figure's crop and callouts are in `figures.json`. Callouts name
   elements by their accessibility label (recorded per shot in
   `<name>.ax.txt`), so they survive layout changes. Open menus aren't in the
   accessibility record, so those use pixel boxes. Callout numbers must match
   the step numbers in the article that uses the figure.

## Pieces

| File | Does |
| --- | --- |
| `make-demo.py` | Builds the made-up projects, sections, favorites and notes. |
| `capture.sh` | Drives the app through each screen and saves raw shots. |
| `grab.py` | Captures only the demo app's windows, without the desktop. |
| `ui.swift` | Clicks, finds elements by label, and lists windows. |
| `annotate.py` | Crops and draws the numbered magenta callouts. |

Demo mode exists only in Debug builds. It also shows home paths as `~` and can
open the launch panel scrolled to the bottom (`OWL_DEMO_SCROLL_BOTTOM`).
