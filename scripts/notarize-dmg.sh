#!/bin/zsh
# Resume a previous submission for the exact same signed image, including
# after a timeout or a temporary failure reaching the ticket service.
set -euo pipefail
project=${0:A:h:h}
cd "$project"
: "${NOTARYTOOL_PROFILE:?Set the notarytool keychain profile name}"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
name="Retongue-$version-macOS-universal"
image="$project/.build/dist/$name.dmg"
# A staging directory lets us verify a replacement before archiving a same-version build.
out=${2:-"$project/Releases/Retongue-$version"}
out=${out:A}
pkg=${1:-"$out/$name.pkg"}
pkg=${pkg:A}
[[ ! -e "$out/$name.dmg" && ! -e "$out/$name.dmg.sha256" ]] || {
  echo "A DMG release already exists. Refusing to overwrite it." >&2
  exit 1
}
(cd "${pkg:h}" && shasum -a 256 -c "${pkg:t}.sha256")
"$project/scripts/check-dmg.sh" "$image" "$pkg" before-notarization
digest=$(shasum -a 256 "$image" | cut -d ' ' -f1)
state="$project/.build/notary-dmg/$digest"
mkdir -p "$state" "$out"
profile=(--keychain-profile "$NOTARYTOOL_PROFILE")
function read_notary_field {
  /usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$1" "$2"
}
if [[ ! -s "$state/submission.json" ]]; then
  xcrun notarytool submit "$image" "${profile[@]}" --no-wait --output-format json > "$state/submission.json"
fi
job=$(read_notary_field "$state/submission.json" id)
echo "Apple submission $job"
xcrun notarytool wait "$job" "${profile[@]}" --timeout 15m || true
xcrun notarytool info "$job" "${profile[@]}" --output-format json > "$state/info.json"
result=$(read_notary_field "$state/info.json" status)
echo "Apple status $result"
if [[ "$result" == 'In Progress' ]]; then
  echo "Run this command again to resume waiting for the same submission." >&2
  exit 75
fi
xcrun notarytool log "$job" "${profile[@]}" > "$state/log.json"
/usr/bin/python3 - "$state" "$name.dmg" "$job" "$digest" <<'PY'
from pathlib import Path
import json
import sys
state, name, job, sha = sys.argv[1:]
item = json.loads((Path(state) / 'info.json').read_text())
log = json.loads((Path(state) / 'log.json').read_text())
for issue in log.get("issues") or []:
    print(issue.get("severity"), issue.get("path"), issue.get("message"))
if not (item["status"] == log["status"] == "Accepted" and item["id"] == log["jobId"] == job
        and log["archiveFilename"] == item["name"] == name and log["sha256"] == sha):
    sys.exit("Missing or mismatched notarization approval")
print("Verified Apple's archive hash and approval. Issues:", len(log.get("issues") or []))
PY
release=$(mktemp -d "$state/release.XXXXXX")
final="$release/$name.dmg"
cp "$image" "$final"
test "$(shasum -a 256 "$final" | cut -d ' ' -f1)" = "$digest"
xcrun stapler staple "$final"
"$project/scripts/check-dmg.sh" "$final" "$pkg"
(cd "$release" && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
mv -n "$final" "$final.sha256" "$out/"
(cd "$out" && shasum -a 256 -c "$name.dmg.sha256")
echo "$out/$name.dmg"
