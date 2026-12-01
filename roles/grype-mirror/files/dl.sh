#!/usr/bin/env bash
# Mirrors the grype v6 vulnerability DB.
#
# Fetches latest.json and the archive it names from upstream, verifies the
# archive checksum, then publishes it into MIRROR_DIR. latest.json is written
# last so grype never sees a pointer to an archive that isn't there yet.
# The previous archive is kept until the new one is live, then older archives
# are removed.
set -euo pipefail

UPSTREAM="${UPSTREAM:-https://grype.anchore.io/databases/v6}"
MIRROR_DIR="${MIRROR_DIR:-/data/databases/v6}"
CURL_OPTS=(-sS -f --retry 3 --retry-delay 5 --max-time 900)

log() { echo "$(date -u +%FT%TZ) $*"; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$MIRROR_DIR"

log "fetching $UPSTREAM/latest.json"
curl "${CURL_OPTS[@]}" -o "$WORK/latest.json" "$UPSTREAM/latest.json"

path=$(jq -r '.path // empty' "$WORK/latest.json")
checksum=$(jq -r '.checksum // empty' "$WORK/latest.json")
status=$(jq -r '.status // empty' "$WORK/latest.json")
if [ -z "$path" ] || [ -z "$checksum" ] || [ "$status" != "active" ]; then
  log "latest.json is missing path/checksum or is not active; keeping current mirror"
  exit 1
fi
case "$path" in */*) log "unexpected path in latest.json: $path"; exit 1 ;; esac

previous=""
if [ -f "$MIRROR_DIR/latest.json" ]; then
  previous=$(jq -r '.path // empty' "$MIRROR_DIR/latest.json")
fi

if [ -f "$MIRROR_DIR/$path" ] && [ "sha256:$(sha256sum "$MIRROR_DIR/$path" | cut -d' ' -f1)" = "$checksum" ]; then
  log "archive $path already mirrored and verified"
else
  log "downloading $path"
  curl "${CURL_OPTS[@]}" -o "$WORK/$path" "$UPSTREAM/$path"
  got="sha256:$(sha256sum "$WORK/$path" | cut -d' ' -f1)"
  if [ "$got" != "$checksum" ]; then
    log "checksum mismatch for $path: got $got, want $checksum; keeping current mirror"
    exit 1
  fi
  mv "$WORK/$path" "$MIRROR_DIR/$path.partial"
  mv "$MIRROR_DIR/$path.partial" "$MIRROR_DIR/$path"
fi

cp "$WORK/latest.json" "$MIRROR_DIR/latest.json.tmp"
mv "$MIRROR_DIR/latest.json.tmp" "$MIRROR_DIR/latest.json"
log "published $path"

for f in "$MIRROR_DIR"/vulnerability-db_*.tar.zst; do
  [ -e "$f" ] || continue
  name=$(basename "$f")
  if [ "$name" != "$path" ] && [ "$name" != "$previous" ]; then
    log "removing old archive $name"
    rm -f "$f"
  fi
done
