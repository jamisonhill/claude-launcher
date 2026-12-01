#!/bin/bash
# Cuts a release: builds, signs, notarizes, publishes to GitHub Releases, and
# updates the Homebrew cask in the tap.
#
#   ./publish.sh 1.0.1
#
# Prerequisites (one-time):
#   xcrun notarytool store-credentials claude-launcher \
#     --apple-id "you@example.com" --team-id HFAWAP3F3Z --password "app-specific-pw"
#
# set -e stops on the first failure, so a botched notarization can never end up
# published as if it had worked.
set -eu

VERSION="${1:?usage: ./publish.sh <version>   e.g. ./publish.sh 1.0.1}"
REPO="jamisonhill/claude-launcher"
TAP_REPO="jamisonhill/homebrew-tap"
TAP_DIR="${TAP_DIR:-$HOME/Ai/Personal/apps/homebrew-tap}"
DMG="dist/OWL-AI-Launcher-$VERSION.dmg"

cd "$(dirname "$0")"

echo "==> Building and notarizing $VERSION …"
VERSION="$VERSION" ./release.sh --notarize

if [ ! -f "$DMG" ]; then
  echo "Expected $DMG but it wasn't produced." >&2
  exit 1
fi

# Refuse to publish something Gatekeeper would still block. Without this the
# cask installs an app that greets every user with a security warning.
echo "==> Confirming the ticket is stapled…"
xcrun stapler validate "$DMG"

echo "==> Tagging v$VERSION …"
git tag -f "v$VERSION"
git push origin main --tags

echo "==> Creating the GitHub release…"
gh release create "v$VERSION" "$DMG" \
  --repo "$REPO" \
  --title "OWL — AI Launcher $VERSION" \
  --generate-notes \
  || gh release upload "v$VERSION" "$DMG" --repo "$REPO" --clobber

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "==> DMG sha256: $SHA"

echo "==> Updating the Homebrew cask…"
if [ ! -d "$TAP_DIR" ]; then
  git clone "https://github.com/$TAP_REPO.git" "$TAP_DIR"
fi
mkdir -p "$TAP_DIR/Casks"
sed -e "s/__VERSION__/$VERSION/g" -e "s/__SHA256__/$SHA/g" \
    Casks/owl-ai-launcher.rb.template > "$TAP_DIR/Casks/owl-ai-launcher.rb"

# The cask was called claude-launcher before the rename. Leaving it behind would
# keep serving a cask whose DMG no longer contains an app by that name.
rm -f "$TAP_DIR/Casks/claude-launcher.rb"

git -C "$TAP_DIR" add -A Casks
git -C "$TAP_DIR" commit -m "owl-ai-launcher $VERSION" || echo "(cask unchanged)"
git -C "$TAP_DIR" push

# Check for Updates…: add this release to the Sparkle appcast on obedworks.com.
# Done after the GitHub release exists, because the appcast entry points at
# that download; publishing the entry first would offer a missing file.
SITE_DIR="${SITE_DIR:-$HOME/Ai/Personal/llc/website}"
APPCAST="$SITE_DIR/public/ai-launcher/appcast.xml"
SIGN_UPDATE=".build/artifacts/sparkle/Sparkle/bin/sign_update"
if [ -f "$APPCAST" ] && [ -x "$SIGN_UPDATE" ]; then
  echo "==> Adding ${VERSION} to the update feed…"
  # Signs with the Obed Works EdDSA key in the login Keychain; prints
  # sparkle:edSignature="…" length="…".
  SIGNATURE="$("$SIGN_UPDATE" "$DMG")"
  python3 - "$APPCAST" "$VERSION" "$SIGNATURE" "${NOTES:-}" <<'PY'
import sys, email.utils
path, version, signature, notes = sys.argv[1:5]
notes = notes or "Bug fixes and improvements."
url = f"https://github.com/jamisonhill/claude-launcher/releases/download/v{version}/OWL-AI-Launcher-{version}.dmg"
item = f"""    <item>
      <title>Version {version}</title>
      <pubDate>{email.utils.formatdate(localtime=True)}</pubDate>
      <sparkle:version>{version}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/jamisonhill/claude-launcher/releases/tag/v{version}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[<p>{notes}</p>]]></description>
      <enclosure url="{url}" type="application/octet-stream" {signature} />
    </item>
"""
text = open(path).read()
if f"<sparkle:shortVersionString>{version}<" in text:
    sys.exit(f"appcast already lists {version}; leaving it alone")
marker = "    <!-- releases, newest first -->\n"
open(path, "w").write(text.replace(marker, marker + item, 1))
PY
  git -C "$SITE_DIR" add "$APPCAST"
  git -C "$SITE_DIR" commit -m "AI Launcher $VERSION in the update feed" || true
  if [ "${DEPLOY:-1}" = "1" ]; then
    echo "==> Deploying obedworks.com so installed copies see ${VERSION}…"
    "$SITE_DIR/deploy.sh"
    git -C "$SITE_DIR" push
  else
    echo "    DEPLOY=0: run $SITE_DIR/deploy.sh to make the update visible."
  fi
else
  echo "    (no appcast at $APPCAST or no sign_update; update feed not changed)"
fi

echo
echo "==> Published. Install with:"
echo "      brew install --cask $TAP_REPO/owl-ai-launcher"
