#!/bin/zsh
# Publishes the universal DMG that build.sh made (signed, notarized) in perez987/AboutThisMac:
#   1. a GitHub Release (tag and title <version>, e.g. 2.0.6, no "v") with the release notes and
#      About.This.Mac-<version>-universal.dmg, tagged on the commit the DMG was built from
#   2. the Sparkle update feed appcast.xml (repository root, on main) pointing at that DMG.
#      This is the feed SUFeedURL in Info.plist reads.
# Then it checks that the DMG URL in the feed can be downloaded.
#
# Everything goes to the fork (REPO below, remote "origin"), never to the upstream repository.
#
# Usage (from anywhere), one change per line:
#   RELEASE_NOTES=$'First change\nSecond change' ./Scripts/publish.sh
#   DRY_RUN=1 RELEASE_NOTES=$'…' ./Scripts/publish.sh     # all the checks, publishes nothing
# The notes are listed on the GitHub Release and added at the top of the feed's description as
# "What's New in About This Mac <version>" (any earlier history there is kept). HTML such as
# <i>…</i> is allowed.
#
# If an earlier run stopped half way (the DMG is on the release but the feed wasn't updated),
# running it again finishes the job instead of uploading the DMG a second time.
#
# Needs: build.sh run first on committed code; main in step with origin/main; `gh` installed and
# signed in (gh auth login); the Sparkle EdDSA private key in the login keychain (the one
# matching SUPublicEDKey in Info.plist). If it was stored under an account other than
# "ed25519", Sparkle's default, run with SPARKLE_ACCOUNT=<name>.

# This script uses zsh syntax: if started with sh/bash, run it again under zsh.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh "$0" "$@"

set -euo pipefail
setopt extended_glob

REPO=perez987/AboutThisMac            # the fork: gh would pick the upstream by default
BRANCH=main                           # SUFeedURL reads the feed from this branch
APP="About This Mac"
REPO_ROOT="${0:A:h:h}"
PROJECT="$REPO_ROOT/Xcode-project/$APP.xcodeproj"
FEED=appcast.xml
APPCAST="$REPO_ROOT/$FEED"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-ed25519}"
DRY_RUN="${DRY_RUN:-0}"
git=(git -C "$REPO_ROOT")

die() { print -ru2 -- "❌ $1"; exit 1; }

# --- Release notes --------------------------------------------------------------------------
[[ "${RELEASE_NOTES:-}" != *']]>'* ]] || die "The release notes can't contain ]]>."
changes=("${(@f)${RELEASE_NOTES:-}}")
changes=(${changes:#[[:space:]]#})           # drop empty lines
(( ${#changes} )) || die "Set RELEASE_NOTES, e.g. RELEASE_NOTES=\$'First change\\nSecond change' $0"
notes=$(printf -- '- %s\n' "${changes[@]}")

# --- Repository -----------------------------------------------------------------------------
command -v gh >/dev/null || die "gh is missing: brew install gh && gh auth login"
gh auth status >/dev/null 2>&1 || die "gh isn't signed in: gh auth login"
[[ -f "$APPCAST" ]] || die "No $APPCAST"

origin=$($git remote get-url origin)
[[ "${${origin%.git}:l}" == *github.com[:/]${REPO:l} ]] || die "origin is $origin, not $REPO."

# The push at the end must carry only the feed commit, and the release must come from code that
# is on GitHub: no uncommitted changes, and main the same as origin/main.
current=$($git rev-parse --abbrev-ref HEAD)
[[ "$current" == "$BRANCH" ]] || die "Switch to $BRANCH first (now on $current)."
$git diff --quiet HEAD -- || { $git status --short --untracked-files=no
  die "Uncommitted changes: commit or discard them first."; }
$git fetch -q origin "$BRANCH"
[[ "$($git rev-parse HEAD)" == "$($git rev-parse "origin/$BRANCH")" ]] \
  || die "$BRANCH isn't the same as origin/$BRANCH: push (or pull) first."

# --- The DMG --------------------------------------------------------------------------------
# build.sh keeps only the latest DMG of each architecture.
dmgs=("$REPO_ROOT/Build/$APP-"*-universal.dmg(N))
(( ${#dmgs} == 1 )) || die "Expected one universal DMG in Build/, found ${#dmgs}: run ./build.sh first."
DMG="$dmgs[1]"

# The commit build.sh built the DMG from; the release is tagged on it.
SOURCE_COMMIT=$(cat "$DMG.commit" 2>/dev/null || true)
case "$SOURCE_COMMIT" in
  "")    die "No ${DMG:t}.commit: rebuild the DMG with build.sh." ;;
  dirty) die "${DMG:t} was built with uncommitted changes: rebuild it from committed code." ;;
esac
$git merge-base --is-ancestor "$SOURCE_COMMIT" "origin/$BRANCH" 2>/dev/null \
  || die "${DMG:t} was built from ${SOURCE_COMMIT:0:7}, which isn't on origin/$BRANCH."

echo "==> Checking ${DMG:t}"
xcrun stapler validate -q "$DMG" || die "${DMG:t} isn't notarized: build it with build.sh and a Developer ID."
spctl -a -t open --context context:primary-signature "$DMG" || die "Gatekeeper rejects ${DMG:t}."

TMP=$(mktemp -d)
cleanup() {
  [[ ! -d "$TMP/mnt/$APP.app" ]] || hdiutil detach -quiet -force "$TMP/mnt" || true
  [[ -d "$TMP/mnt/$APP.app" ]] || rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Read the version from the app that users will get, not from the project.
mkdir "$TMP/mnt"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$TMP/mnt" "$DMG"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$TMP/mnt/$APP.app/Contents/Info.plist"; }
VERSION=$(plist CFBundleShortVersionString)
BUILD=$(plist CFBundleVersion)
MINIMUM=$(plist LSMinimumSystemVersion)
PUBLIC_KEY=$(plist SUPublicEDKey)
hdiutil detach -quiet "$TMP/mnt" || hdiutil detach -quiet -force "$TMP/mnt"

TAG="$VERSION"
ASSET="About.This.Mac-$VERSION-universal.dmg"     # GitHub doesn't allow spaces in asset names
URL="https://github.com/$REPO/releases/download/$TAG/$ASSET"
[[ "${DMG:t}" == "$APP-$VERSION-universal.dmg" ]] || die "${DMG:t} holds version $VERSION."

# Checks that a URL downloads (following GitHub's redirect), trying a few times.
url_ok() {
  local code
  for attempt in 1 2 3 4 5; do
    code=$(curl -sIL -o /dev/null -w '%{http_code}' "$1" || true)
    [[ "$code" == 200 ]] && return 0
    sleep 3
  done
  echo "    $1 answered HTTP $code"
  return 1
}

# --- What is already published (an earlier run may have stopped half way) -------------------
# The list includes drafts, and fails (rather than looking empty) if GitHub can't be reached.
releases=$(gh release list --repo "$REPO" --limit 1000 --json tagName -q '.[].tagName')
release_exists=0 asset_uploaded=0
if grep -qxF -- "$TAG" <<< "$releases"; then
  release_exists=1
  remote_digest=$(gh release view "$TAG" --repo "$REPO" --json assets \
    -q ".assets[] | select(.name == \"$ASSET\") | .digest")
  [[ -z "$remote_digest" ]] || asset_uploaded=1
fi
feed_value() { sed -n "s:.*<sparkle\:$1>\(.*\)</sparkle\:$1>.*:\1:p" "$APPCAST" | head -1; }
feed_version=$(feed_value shortVersionString)
feed_build=$(feed_value version)
feed_url=$(sed -n 's:.*url="\([^"]*\)".*:\1:p' "$APPCAST" | head -1)

if (( asset_uploaded )) && [[ "$feed_version" == "$VERSION" && "$feed_url" == "$URL" ]]; then
  echo "$APP $VERSION is already published (release $TAG and $FEED)."
  url_ok "$URL" || exit 1
  echo "    $URL downloads."
  echo "    For a new release raise MARKETING_VERSION and CURRENT_PROJECT_VERSION first."
  exit 0
fi

# Sparkle compares build numbers: without a higher one nobody is offered the update.
[[ "$BUILD" == <-> && "$feed_build" == <-> ]] || die "Build numbers must be integers (app: $BUILD, feed: $feed_build)."
(( 10#$BUILD > 10#$feed_build )) \
  || die "Build $BUILD isn't higher than $feed_build, the one in $FEED: raise CURRENT_PROJECT_VERSION and rebuild."

if (( asset_uploaded )); then
  echo "==> $ASSET is already on release $TAG but $FEED doesn't point at it yet: finishing the job."
  # The feed's signature is made from the local DMG, so the uploaded one must be the same file.
  [[ "$remote_digest" == "sha256:$(shasum -a 256 < "$DMG" | cut -d' ' -f1)" ]] || {
    die "The $ASSET on release $TAG isn't the DMG in Build/: delete it from the release and run again."; }
fi

# gh ignores --target when the tag exists, so it must already be on the right commit.
tag_commit=$($git ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}" | tail -1 | cut -f1)
[[ -z "$tag_commit" || "$tag_commit" == "$SOURCE_COMMIT" ]] \
  || die "Tag $TAG is on ${tag_commit:0:7}, but the DMG was built from ${SOURCE_COMMIT:0:7}."

echo "==> $APP $VERSION ($BUILD) → $REPO $TAG, built from ${SOURCE_COMMIT:0:7}"

# --- Sparkle signature ----------------------------------------------------------------------
echo "==> Signing the update for Sparkle (keychain account: $SPARKLE_ACCOUNT)"
# Sparkle's tools come with the Swift package, in the DerivedData folder build.sh uses.
settings=$(xcodebuild -project "$PROJECT" -scheme "$APP" -configuration Release -showBuildSettings 2>&1) \
  || { print -r -- "$settings"; die "xcodebuild -showBuildSettings failed"; }
products=$(awk -F' = ' '$1 ~ /^ *BUILD_DIR$/ { print $2; exit }' <<< "$settings")
SPARKLE_BIN="${products%/Build/*}/SourcePackages/artifacts/sparkle/Sparkle/bin"
[[ -x "$SPARKLE_BIN/sign_update" ]] || die "No sign_update in $SPARKLE_BIN: run build.sh first."

# An update signed with another key would be refused by every installed copy.
key=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p) || die "No Sparkle key in the keychain: $key"
[[ "$key" == "$PUBLIC_KEY" ]] || die "The Sparkle key in the keychain doesn't match SUPublicEDKey in the app."
# Prints: sparkle:edSignature="…" length="…"
signature=$("$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" "$DMG")

# --- New feed (written to a temporary file, so a problem shows up before publishing) --------
APPCAST="$APPCAST" OUTPUT="$TMP/$FEED" APPNAME="$APP" VERSION="$VERSION" BUILD="$BUILD" \
MINIMUM="$MINIMUM" SIGNATURE="$signature" URL="$URL" CHANGES="${(pj:\n:)changes}" \
PUBDATE="$(LC_ALL=C date "+%a, %d %b %Y %H:%M:%S %z")" \
/usr/bin/python3 - <<'PY'
import os, re, sys

e = os.environ
with open(e["APPCAST"], encoding="utf-8") as f:
    xml = f.read()

start = xml.find("<item>")
end = xml.find("</item>", start)
if start < 0 or end < 0:
    sys.exit("appcast.xml: no <item> found")
item = xml[start:end]

def replace(pattern, new):
    global item
    item, n = re.subn(pattern, lambda m: new, item, count=1, flags=re.S)
    if n != 1:
        sys.exit(f"appcast.xml: {pattern!r} not found in <item>")

v = e["VERSION"]
sig = re.search(r'sparkle:edSignature="([^"]+)"', e["SIGNATURE"])
length = re.search(r'length="(\d+)"', e["SIGNATURE"])
if not sig or not length:
    sys.exit("sign_update output not understood: " + e["SIGNATURE"])

replace(r"<title>.*?</title>", f"<title>Version {v}</title>")
replace(r"<pubDate>.*?</pubDate>", f"<pubDate>{e['PUBDATE']}</pubDate>")
for tag, value in (("version", e["BUILD"]), ("shortVersionString", v),
                   ("minimumSystemVersion", e["MINIMUM"])):
    replace(rf"<sparkle:{tag}>.*?</sparkle:{tag}>", f"<sparkle:{tag}>{value}</sparkle:{tag}>")
replace(r"<enclosure\b.*?/>",
        "<enclosure\n"
        f"                url=\"{e['URL']}\"\n"
        f"                length=\"{length.group(1)}\"\n"
        f"                sparkle:edSignature=\"{sig.group(1)}\"\n"
        "                type=\"application/octet-stream\"\n"
        "            />")

pad = " " * 16
block = (f"\n{pad}<h3>What's New in {e['APPNAME']} {v}</h3>\n{pad}<ul>\n"
         + "".join(f"{pad}    <li>{c.strip()}</li>\n" for c in e["CHANGES"].split("\n"))
         + f"{pad}</ul>")
# Add on top of an existing CDATA history, or turn an empty/plain <description> into one.
item, n = re.subn(r"(<description[^>]*><!\[CDATA\[)", lambda m: m.group(1) + block, item, count=1)
if n != 1:
    replace(r"<description\b[^>]*?(?:/>|>.*?</description>)",
            f"<description><![CDATA[{block}\n            ]]></description>")

with open(e["OUTPUT"], "w", encoding="utf-8") as f:
    f.write(xml[:start] + item + xml[end:])
PY
xmllint --noout "$TMP/$FEED" || die "The new $FEED isn't valid XML."

if [[ "$DRY_RUN" == 1 ]]; then
  echo "==> DRY_RUN: nothing was published. Release notes:"
  print -r -- "$notes"
  echo "==> Changes to $FEED:"
  diff -u "$APPCAST" "$TMP/$FEED" || true
  exit 0
fi

# --- GitHub Release -------------------------------------------------------------------------
if (( ! asset_uploaded )); then
  cp "$DMG" "$TMP/$ASSET"
  if (( release_exists )); then
    echo "==> Adding $ASSET to release $TAG"
    gh release upload "$TAG" "$TMP/$ASSET" --repo "$REPO"
  else
    echo "==> Creating GitHub Release $TAG with $ASSET"
    gh release create "$TAG" "$TMP/$ASSET" --repo "$REPO" --target "$SOURCE_COMMIT" \
      --title "$VERSION" --notes "$notes"
  fi
fi

# --- Check the download, then announce it in the feed ---------------------------------------
echo "==> Checking that the DMG downloads"
url_ok "$URL" || die "The DMG can't be downloaded, so $FEED wasn't updated. Check release $TAG (is it a draft?) and run again."

echo "==> Updating $FEED"
cat "$TMP/$FEED" > "$APPCAST"
$git add "$FEED"
$git commit -q -m "Publish update feed for $APP $VERSION" -- "$FEED"
$git push -q origin "$BRANCH" || die "$FEED is committed but not pushed: run git push origin $BRANCH."

echo "==> Done: https://github.com/$REPO/releases/tag/$TAG"
echo "    (raw.githubusercontent.com may serve the old $FEED for a few minutes)"
