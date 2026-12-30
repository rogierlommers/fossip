#!/bin/sh

# Builds and publishes the Mac app. See README.md in this folder.

set -eu

usage() {
  cat >&2 <<'USAGE'
Usage: release.sh dry-run <version>   build and package without Developer ID or notarization
       release.sh build   <version>   build, sign, notarize, and package; publishes nothing
       release.sh publish <version>   create the GitHub release from an earlier build and update the Homebrew tap
USAGE
  exit 2
}

fail() {
  echo "error: $*" >&2
  exit 1
}

[ $# -eq 2 ] || usage
COMMAND=$1
VERSION=$2
case "$COMMAND" in dry-run | build | publish) ;; *) usage ;; esac
printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "the version must look like 1.2.3"

RELEASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MACOS_DIR=$(dirname -- "$RELEASE_DIR")
REPO=rogierlommers/fossip
TAP_URL=https://github.com/rogierlommers/homebrew-tap.git
NOTARY_PROFILE=${FOSSIP_NOTARY_PROFILE:-fossip-notary}
TAG="macos-v$VERSION"

# A dry run has its own folder, so publish can never pick up its unsigned result.
if [ "$COMMAND" = dry-run ]; then
  OUT="$MACOS_DIR/build/dry-run-$VERSION"
else
  OUT="$MACOS_DIR/build/$VERSION"
fi
ZIP="$OUT/Fossip-$VERSION.zip"
CASK="$OUT/fossip.rb"

cd "$MACOS_DIR"

if [ "$COMMAND" = publish ]; then
  [ -f "$OUT/COMMIT" ] || fail "no finished build of $VERSION; run: release.sh build $VERSION"
  COMMIT=$(cat "$OUT/COMMIT")
  SHA256=$(shasum -a 256 "$ZIP" | cut -d ' ' -f 1)
  grep -q "\"$SHA256\"" "$CASK" || fail "$ZIP does not match the checksum in $CASK"
  git fetch --quiet origin main
  git merge-base --is-ancestor "$COMMIT" origin/main || fail "commit $COMMIT is not on origin/main yet; push it first"

  # Cloned before anything is published, so an unreachable tap stops the release early.
  TAP_DIR=$(mktemp -d)
  trap 'rm -rf "$TAP_DIR"' EXIT
  git clone --quiet --depth 1 "$TAP_URL" "$TAP_DIR"

  # A second run after a failed tap update finds the release already there and only finishes the tap.
  if PUBLISHED=$(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].digest' 2>/dev/null); then
    [ "$PUBLISHED" = "sha256:$SHA256" ] || fail "$TAG is already published with another zip; release a new version"
    echo "$TAG is already published with this zip."
  else
    gh release create "$TAG" "$ZIP" --repo "$REPO" --target "$COMMIT" \
      --title "Fossip for Mac $VERSION" --generate-notes
  fi

  mkdir -p "$TAP_DIR/Casks"
  cp "$CASK" "$TAP_DIR/Casks/fossip.rb"
  git -C "$TAP_DIR" add Casks/fossip.rb
  if git -C "$TAP_DIR" diff --cached --quiet; then
    echo "The Homebrew tap already has this cask."
  else
    git -C "$TAP_DIR" commit --quiet -m "feat: Update Fossip to $VERSION"
    git -C "$TAP_DIR" push --quiet origin HEAD || fail "the tap was not updated; run publish again to retry"
    echo "Updated the Homebrew tap to $VERSION."
  fi
  exit 0
fi

if [ "$COMMAND" = build ]; then
  [ -z "$(git status --porcelain)" ] || fail "commit or stash your changes first"
  security find-identity -v -p codesigning | grep -q '"Developer ID Application:' ||
    fail "no Developer ID Application certificate in the keychain"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null ||
    fail "notarization profile '$NOTARY_PROFILE' does not work; see README.md"
fi

rm -rf "$OUT"
mkdir -p "$OUT"
ARCHIVE="$OUT/Fossip.xcarchive"

# The build number only has to go up, and the commit count does.
set -- MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)"
if [ "$COMMAND" = dry-run ]; then
  set -- "$@" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
fi

echo "Building Fossip ${VERSION}…"
xcodebuild -quiet -project Fossip.xcodeproj -scheme Fossip -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive "$@"

if [ "$COMMAND" = dry-run ]; then
  ditto "$ARCHIVE/Products/Applications/Fossip.app" "$OUT/Fossip.app"
else
  xcodebuild -quiet -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT" \
    -exportOptionsPlist "$RELEASE_DIR/ExportOptions.plist"
fi

APP="$OUT/Fossip.app"
codesign --verify --deep --strict "$APP"
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Fossip")
for ARCH in arm64 x86_64; do
  case " $ARCHS " in *" $ARCH "*) ;; *) fail "the app is not a universal binary: $ARCHS" ;; esac
done
BUILT_VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
[ "$BUILT_VERSION" = "$VERSION" ] || fail "the app says it is version $BUILT_VERSION"

if [ "$COMMAND" = build ]; then
  echo "Notarizing (this waits for Apple)…"
  ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
  xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait \
    --output-format json >"$OUT/notarization.json" || { cat "$OUT/notarization.json" >&2; fail "notarization failed"; }
  STATUS=$(plutil -extract status raw "$OUT/notarization.json")
  if [ "$STATUS" != Accepted ]; then
    xcrun notarytool log "$(plutil -extract id raw "$OUT/notarization.json")" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fail "notarization ended with status $STATUS"
  fi
  rm "$OUT/notarize.zip"
  # The ticket goes into the app itself, so the zip is made again after this.
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"
fi

ditto -c -k --keepParent "$APP" "$ZIP"
SHA256=$(shasum -a 256 "$ZIP" | cut -d ' ' -f 1)
sed -e "s/@VERSION@/$VERSION/" -e "s/@SHA256@/$SHA256/" "$RELEASE_DIR/fossip.rb.template" >"$CASK"

if [ "$COMMAND" = build ]; then
  # Written last: publish takes this file as proof that every step above succeeded.
  git rev-parse HEAD >"$OUT/COMMIT"
fi

echo "App:  $APP"
echo "Zip:  $ZIP"
echo "Cask: $CASK"
