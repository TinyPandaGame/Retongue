"""Exercise postinstall without registering an input source or changing any account."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import time


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def check_postinstall(script):
    # Replace the login session and all privileged commands with a trace.
    text = script.read_text()
    require("--prepare-dictionaries" in text, "postinstall does not prepare dictionaries")
    text = text.replace("/usr/bin/stat", "mock_user").replace("/usr/bin/id", "mock_uid")
    text = text.replace("/bin/launchctl", "mock_asuser").replace("/bin/sleep", "true")
    text = text.replace('[[ -x "$lsregister" ]]', "true")
    harness = """
mock_user() { echo "$TEST_USER" }
mock_uid() { echo 501 }
mock_asuser() {
  [[ "$1" == asuser && "$2" == 501 && "$3" == /usr/bin/sudo &&
     "$4" == -H && "$5" == -u && "$6" == "$TEST_USER" ]] || exit 65
  echo "${@:7}" >> "$TRACE"
  [[ "$@" != *--prepare-dictionaries* || "$FAIL" == 0 ]]
}
"""
    with tempfile.TemporaryDirectory() as folder:
        for user, volume, fail in [("test", "/", 0), ("test", "/", 1),
                                   ("test", "/Volumes/Other", 0), ("root", "/", 0),
                                   ("loginwindow", "/", 0), ("_mbsetupuser", "/", 0)]:
            trace = Path(folder) / "calls"
            trace.write_text("")
            result = subprocess.run(["/bin/zsh", "-f", "-c", harness + text, "postinstall",
                                     "example.pkg", "/", volume], capture_output=True,
                                    env=dict(os.environ, TEST_USER=user, FAIL=str(fail), TRACE=str(trace)))
            calls = trace.read_text().splitlines()
            if user != "test" or volume != "/":
                require(result.returncode == 0 and not calls, "Expected deferred setup")
                continue
            require(calls and calls[0].endswith("/RetongueIME --prepare-dictionaries"),
                    "Expected dictionary preparation before registration")
            if fail:
                require(result.returncode == 1 and len(calls) == 1, "Failed preparation must stop setup")
            else:
                require(result.returncode == 0 and any(c.endswith("--install-input-source") for c in calls),
                        "Registration was not reached")
    print("Installer order, error handling and deferred setup OK")


def check_app(app, cpu):
    # The executable requires a supported install path. Use a private test home.
    with tempfile.TemporaryDirectory() as folder:
        home = Path(folder).resolve()
        staged = home / "Library/Input Methods/Retongue.app"
        staged.parent.mkdir(parents=True)
        subprocess.run(["ditto", app, staged], check=True)
        env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))
        command = ["/usr/bin/arch", "-" + cpu, staged / "Contents/MacOS/RetongueIME",
                   "--prepare-dictionaries"]
        tables = home / "Library/Application Support/Retongue/Rime/build"
        for stage in ["install", "repeat"]:
            start = time.monotonic()
            subprocess.run(command, check=True, env=env, timeout=120)
            files = sorted(tables.glob("*.bin"))
            require(len(files) == 7 and all(f.stat().st_size for f in files), "Incomplete tables")
            current = [(f.name, f.stat().st_mtime_ns) for f in files]
            if stage == "install":
                original = current
            else:
                require(current == original, "Repeated installation rewrote the dictionaries")
            print(f"{cpu} {stage}: 7 tables in {time.monotonic() - start:.2f}s")


if __name__ == "__main__":
    check_postinstall(Path(sys.argv[1]))
    if len(sys.argv) == 3:
        for architecture in ["arm64", "x86_64"]:
            check_app(Path(sys.argv[2]), architecture)
