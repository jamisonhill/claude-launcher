#!/usr/bin/env python3
"""Build the made-up project library used for support-site screenshots.

    python3 make-demo.py <demo-dir>

Creates <demo-dir>/home/Code/<projects…> (real folders, so the scanner and
the resume-note reader work) and <demo-dir>/support/{config,library,prefs}.json.
Run a Debug build with OWL_DEMO_HOME=<demo-dir>/home and
OWL_DEMO_DIR=<demo-dir>/support and the app shows this library instead of
yours; nothing under ~/Library/Application Support/ClaudeLauncher is touched.
"""
import json
import shutil
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

# name: (marker files, RESUME.md text or None)
PROJECTS = {
    "acme-storefront": ([".git", "package.json", "CLAUDE.md"],
        "# Resume\n\n## Next action\n1. Wire the checkout page to the new payments API.\n"),
    "harbor-dental-site": ([".git", "index.html"], None),
    "northwind-api": ([".git", "pyproject.toml"],
        "# Resume\n\nBlocked: waiting on staging database credentials from the client.\n"),
    "invoice-portal": ([".git", "package.json"], None),
    "menubar-weather": ([".git", "Package.swift", "CLAUDE.md"],
        "# Resume\n\n## Next steps\n- Add a widget for the lock screen.\n"),
    "photo-renamer": ([".git", "Package.swift"], None),
    "focus-timer": ([".git", "Package.swift"], None),
    "recipe-box": ([".git", "package.json"], None),
    "family-budget": (["requirements.txt"], None),
    "blog": ([".git", "Gemfile"], None),
    "dotfiles": ([".git", "Makefile"], None),
    "ml-experiments": (["pyproject.toml"], None),
    "scratch": ([], None),
}

SECTIONS = {
    "Client Work": ["acme-storefront", "harbor-dental-site", "northwind-api", "invoice-portal"],
    "Mac Apps": ["menubar-weather", "photo-renamer", "focus-timer"],
    "Personal": ["recipe-box", "family-budget", "blog", "dotfiles"],
}
# Left out of every section, so they show under Unsorted.
UNSORTED = ["ml-experiments", "scratch"]

FAVORITES = ["acme-storefront", "menubar-weather"]
ALIASES = {"harbor-dental-site": "Harbor Dental"}
# Most recent first; minutes ago.
RECENT = [("acme-storefront", 12), ("menubar-weather", 95), ("northwind-api", 60 * 26),
          ("recipe-box", 60 * 50), ("blog", 60 * 24 * 6)]
THEMES = {"acme-storefront": "Midnight", "menubar-weather": "Amber",
          "northwind-api": "Sepia", "recipe-box": "Forest"}


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    demo = Path(sys.argv[1]).resolve()
    shutil.rmtree(demo, ignore_errors=True)
    code = demo / "home" / "Code"
    support = demo / "support"
    support.mkdir(parents=True)

    projects = []
    for name, (markers, resume) in PROJECTS.items():
        folder = code / name
        folder.mkdir(parents=True)
        for marker in markers:
            path = folder / marker
            if marker == ".git":
                path.mkdir()
            else:
                path.write_text("")
        (folder / "README.md").write_text(f"# {name}\n")
        if resume:
            (folder / ".planning").mkdir()
            (folder / ".planning" / "RESUME.md").write_text(resume)
        projects.append({
            "path": str(folder),
            "name": name,
            "displayPath": f"~/Code/{name}",
            "isGitRepo": ".git" in markers,
        })

    path_of = {p["name"]: p["path"] for p in projects}
    sections = [{"id": str(uuid.uuid4()).upper(), "name": name,
                 "projectPaths": [path_of[n] for n in names]}
                for name, names in SECTIONS.items()]

    now = datetime.now(timezone.utc)
    iso = lambda minutes: (now - timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")
    prefs = {
        "favorites": [path_of[n] for n in FAVORITES],
        "aliases": {path_of[n]: alias for n, alias in ALIASES.items()},
        "lastUsed": {path_of[n]: iso(m) for n, m in RECENT},
        "terminalTheme": {path_of[n]: t for n, t in THEMES.items()},
        "lastModel": {path_of["acme-storefront"]: "opus", path_of["northwind-api"]: "sonnet"},
        "permissionMode": {path_of["acme-storefront"]: "acceptEdits"},
        "effort": {path_of["acme-storefront"]: "high"},
        # Every section open, so the screenshots show the whole library.
        "sectionExpanded": {**{s["id"]: True for s in sections},
                            "FAVORITES": True, "RECENT": True, "UNSORTED": True},
    }

    write = lambda name, data: (support / name).write_text(json.dumps(data, indent=2))
    write("config.json", {"roots": ["~/Code"]})
    write("library.json", {"projects": projects, "sections": sections})
    write("prefs.json", prefs)
    print(demo)
    return 0


if __name__ == "__main__":
    sys.exit(main())
