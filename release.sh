#!/bin/sh
# Build committed public sources; the release key is available only to offline signing.
set -eu
REPO=$(git rev-parse --show-toplevel)
# Docker and Git on Windows need C:/ paths, and Git Bash must leave container paths alone.
export MSYS_NO_PATHCONV=1
real() { (cd "$1" && if command -v cygpath >/dev/null; then cygpath -m "$(pwd -P)"; else pwd -P; fi); }
REPO=$(real "$REPO")
: "${KEY_DIR:?Set KEY_DIR to an external folder containing release.jks and pass.txt}"
KEY_DIR=$(real "$KEY_DIR")
case "$KEY_DIR/" in "$REPO/"*) echo 'KEY_DIR must be outside the repository' >&2; exit 1 ;; esac
[ -f "$KEY_DIR/release.jks" ] && [ -f "$KEY_DIR/pass.txt" ] || { echo 'Missing release.jks or pass.txt' >&2; exit 1; }
REV=$(git -C "$REPO" rev-parse HEAD)
TEMP=$(real "$(mktemp -d)")
trap 'rm -rf "$TEMP"' EXIT HUP INT TERM
git clone --no-local --no-checkout "$REPO" "$TEMP/source"
git -C "$TEMP/source" checkout --detach "$REV"
[ ! -e "$TEMP/source/personal" ] || { echo 'Refusing release: personal/ exists in HEAD' >&2; exit 1; }
docker build -t one-thing-release-builder "$TEMP/source"
# SDK_MOUNTS is split into words on purpose: "-v my-ndk:/opt/android-sdk-linux/ndk:ro ..."
docker run --rm -e PERSONAL=0 ${SDK_MOUNTS:-} -v "$TEMP/source:/w" one-thing-release-builder
mkdir "$TEMP/sign"
cp "$TEMP/source/OneThing.apk" "$TEMP/sign/checked.apk"
docker run --rm --network none --entrypoint sh -v "$TEMP/sign:/out" -v "$KEY_DIR:/keys:ro" one-thing-release-builder -ceu '
  TOOLS=$(find /opt/android-sdk-linux/build-tools -name apksigner -type f | sort | tail -1)
  TOOLS=${TOOLS%/apksigner}
  "$TOOLS/zipalign" -f -p 4 /out/checked.apk /out/aligned.apk
  "$TOOLS/apksigner" sign --ks /keys/release.jks --ks-pass file:/keys/pass.txt \
    --out /out/OneThing.apk /out/aligned.apk
  "$TOOLS/apksigner" verify --verbose --print-certs /out/OneThing.apk
  sha256sum /out/OneThing.apk
'
cp "$TEMP/sign/OneThing.apk" "$REPO/OneThing.apk"
