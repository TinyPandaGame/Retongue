"""Collect license text for the locked native build, without local paths."""
import json
import sys
from collections import defaultdict
from pathlib import Path

groups = defaultdict(list)
for package in json.load(sys.stdin)["packages"]:
    if package["name"] == "dsime":
        continue
    root = Path(package["manifest_path"]).parent
    if package["license"] == "Unicode-3.0":
        if (root / "LICENSE").read_bytes() != Path("Core/licenses/Unicode-ICU4X.txt").read_bytes():
            sys.exit("Review the new Unicode license before packaging.")
        continue
    if package["name"] == "unicode-ident":
        if (root / "LICENSE-UNICODE").read_bytes() != Path("Core/licenses/Unicode-ident.txt").read_bytes():
            sys.exit("Review the new unicode-ident license before packaging.")
    if "MIT" in package["license"]:
        name = "LICENSE-MIT" if (root / "LICENSE-MIT").is_file() else "LICENSE"
    elif "Apache-2.0" in package["license"]:
        name = "LICENSE-APACHE" if (root / "LICENSE-APACHE").is_file() else "LICENSE"
    else:
        sys.exit("Review the new license for " + package["name"])
    if name == "LICENSE" and not (root / name).exists() and (root / "LICENSE.md").is_file():
        name = "LICENSE.md"
    for notice in [root / name, *sorted(root.glob("NOTICE*"))]:
        groups[notice.read_text(encoding="utf-8").strip()].append(
            package["name"] + " " + package["version"]
        )

for text, names in sorted(groups.items(), key=lambda item: sorted(item[1])):
    print(", ".join(sorted(names)), text, "", sep="\n\n")
