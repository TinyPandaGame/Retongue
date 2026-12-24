"""Check both slices in a staged app or an expanded installer payload."""
import plistlib
import re
import subprocess
import sys
from pathlib import Path

def require(ok, message):
    if not ok:
        sys.exit(message)

def run(*command):
    return subprocess.check_output(command, text=True)

def verify(app):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    require(info["LSMinimumSystemVersion"] == "13.0", "Expected macOS 13.0 in Info.plist")
    executable = contents / "MacOS" / info["CFBundleExecutable"]
    library = contents / "Frameworks/librime.1.dylib"
    allowed = {executable, library}
    for folder in [contents / "MacOS", contents / "Frameworks"]:
        for item in folder.iterdir():
            if not item.name.startswith("._"):
                require(item in allowed and not item.is_symlink(), f"Unexpected payload: {item}")
    for binary in [executable, library]:
        require(str(Path.home()).encode() not in binary.read_bytes(), f"Build home leaked into {binary.name}")
        require(set(run("lipo", "-archs", binary).split()) == {"arm64", "x86_64"},
                f"Missing universal slices: {binary}")
        for arch in ["arm64", "x86_64"]:
            commands = run("otool", "-arch", arch, "-l", binary)
            minimum = re.search(r"^\s*(?:minos|version)\s+([0-9.]+)\s*$", commands, re.M)
            require(minimum, f"No minimum version in {binary} ({arch})")
            version = tuple(map(int, minimum[1].split(".")))
            require(version <= (13, 0, 0), f"{binary} ({arch}) requires {minimum[1]}")
            deps = run("otool", "-arch", arch, "-L", binary).splitlines()[1:]
            deps = [line.strip().split(" (compatibility version")[0] for line in deps if line.strip()]
            require("@rpath/librime.1.dylib" in deps, f"Missing Rime reference: {binary} ({arch})")
            for dep in deps:
                require(dep.startswith(("/usr/lib/", "/System/Library/")) or
                        dep == "@rpath/librime.1.dylib", f"External dependency: {dep}")
            rpaths = re.findall(r"^\s*path (.+?) \(offset \d+\)", commands, re.M)
            if binary == executable:
                require("@executable_path/../Frameworks" in rpaths, f"Missing Frameworks rpath ({arch})")
            for path in rpaths:
                require(path in {"@executable_path/../Frameworks", "@loader_path", "/usr/lib/swift"},
                        f"Unbundled search path: {path}")
            print(f"{binary.name} {arch} macOS {minimum[1]}", file=sys.stderr)
    for item in contents.rglob("*"):
        if item.name.startswith("._"):
            continue
        if item.is_file():
            require(not re.search(rb"sk-[A-Za-z0-9_-]{24,}|BEGIN ([A-Z ]+ )?PRIVATE KEY", item.read_bytes()),
                    f"Potential credential in {item.name}")
        require(not any(marker in item.name.lower() for marker in
                        ("jyut6ping3.maps", ".userdb", "config.json", ".log", ".env")),
                f"Private or excluded resource: {item.name}")
    run("codesign", "--verify", "--deep", "--strict", app)

if __name__ == "__main__":
    verify(Path(sys.argv[1]))
