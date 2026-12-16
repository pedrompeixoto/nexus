#!/usr/bin/env python3
"""Run copies of Nexus side by side, for development and QA.

    run_app.py dev [worktree]   rebuild and relaunch whenever the source changes
    run_app.py qa [ref] [--home DIR]
                                build a commit and launch it; it never reloads

Each copy gets its own name, bundle identifier, settings and build folder, so
several can run and build at once. Needs only the python3 that comes with
Xcode's command line tools.
"""

import argparse
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

CHECKOUT = Path(__file__).resolve().parents[3]
APP_DIR = Path("apps/macos")
# What goes into the app. Older worktrees may not have every folder.
SOURCE_DIRS = ("Nexus", "NexusHook")
POLL_SECONDS = 0.5


def say(message):
    print(f"[{time.strftime('%H:%M:%S')}] {message}", flush=True)


def git(*args):
    result = subprocess.run(["git", "-C", str(CHECKOUT), *args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(result.stderr.strip() or f"git {args[0]} failed")
    return result.stdout.strip()


def main_checkout():
    return Path(git("rev-parse", "--path-format=absolute", "--git-common-dir")).parent


def slug(text):
    """PER-110 from a branch such as feature/per-110-fix, or the text made safe."""
    issue = re.search(r"\bper-\d+", text, re.IGNORECASE)
    return re.sub(r"[^a-z0-9]+", "-", (issue.group() if issue else text).lower()).strip("-")


class AppCopy:
    """One separately named copy of the app, built from `source`."""

    def __init__(self, kind, label, source, output):
        self.source = source
        self.output = output
        self.name = f"Nexus {kind} {label}".strip()
        self.identifier = ".".join(filter(None, ["com.pmpp.Nexus", kind.lower(), label]))
        self.bundle = output / f"{self.name}.app"
        self.log = output / "build.log"

    def build(self):
        self.output.mkdir(parents=True, exist_ok=True)
        with self.log.open("w") as log:
            status = subprocess.run(
                ["xcodebuild", "-project", "Nexus.xcodeproj", "-scheme", "Nexus",
                 "-configuration", "Debug", "-derivedDataPath", str(self.output / "DerivedData"),
                 "build"],
                cwd=self.source / APP_DIR, stdout=log, stderr=subprocess.STDOUT,
            ).returncode
        if status == 0:
            return True
        # Compiler, linker and xcodebuild errors, without Xcode's own diagnostics.
        pattern = re.compile(r"(/.+?:\d+:\d+: |[\w-]+: )?error: |ld: ")
        errors = [line for line in self.log.read_text(errors="replace").splitlines() if pattern.match(line)]
        for line in list(dict.fromkeys(errors))[:20]:
            print(f"  {line}", flush=True)
        say(f"Build failed. Full log: {self.log}")
        return False

    def install(self):
        """Copy the build under its own name, so a later build can't change it while it runs."""
        shutil.rmtree(self.bundle, ignore_errors=True)
        built = self.output / "DerivedData/Build/Products/Debug/Nexus.app"
        shutil.copytree(built, self.bundle, symlinks=True)
        info = self.bundle / "Contents/Info.plist"
        values = plistlib.loads(info.read_bytes())
        values.update(
            CFBundleIdentifier=self.identifier,
            CFBundleName=self.name,
            CFBundleDisplayName=self.name,
        )
        info.write_bytes(plistlib.dumps(values))
        # Changing Info.plist breaks the signature, so sign again to run locally.
        subprocess.run(
            ["codesign", "--force", "--sign", "-", "--preserve-metadata=entitlements,flags", str(self.bundle)],
            check=True, capture_output=True,
        )

    def pids(self):
        pattern = "^" + re.escape(str(self.bundle / "Contents/MacOS/Nexus"))
        result = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True)
        return [int(pid) for pid in result.stdout.split()]

    def quit(self):
        for pid in self.pids():
            # A normal quit, unlike a signal, lets the app stop its child processes.
            subprocess.run(
                ["osascript", "-l", "JavaScript", "-e",
                 f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier({pid}).terminate'],
                capture_output=True,
            )
        deadline = time.monotonic() + 5
        while self.pids() and time.monotonic() < deadline:
            time.sleep(0.1)
        for pid in self.pids():
            os.kill(pid, signal.SIGKILL)

    def launch(self, *arguments, background, home=None):
        command = ["open", "-n"] + (["-g"] if background else [])
        if home:
            # Foundation's override for the home folder. HOME stays as it is, so
            # the app still finds gh's login.
            command += ["--env", f"CFFIXED_USER_HOME={home}"]
        command.append(str(self.bundle))
        subprocess.run(command + (["--args", *arguments] if arguments else []), check=True)


def snapshot(source):
    """Every file the app is built from, with its modification time and size."""
    files = {}
    app = source / APP_DIR
    paths = [app / "Nexus.xcodeproj/project.pbxproj"]
    for folder in SOURCE_DIRS:
        paths += (app / folder).rglob("*")  # Empty if there's no such folder.
    for path in paths:
        try:
            if path.name != ".DS_Store" and path.is_file():
                stat = path.stat()
                files[path] = (stat.st_mtime_ns, stat.st_size)
        except FileNotFoundError:
            pass  # Deleted while we looked.
    return files


def dev(worktree):
    source = CHECKOUT
    if worktree:
        candidates = [Path(worktree).expanduser(), main_checkout() / ".worktrees" / worktree]
        source = next((c.resolve() for c in candidates if (c / APP_DIR / "Nexus").is_dir()), None)
        if source is None:
            sys.exit(f"No worktree at {' or '.join(map(str, candidates))}")
    label = "" if source == main_checkout() else slug(source.name)
    app = AppCopy("Dev", label, source, source / APP_DIR / "build/dev")

    say(f"{app.name}: watching {' and '.join(SOURCE_DIRS)} in {source / APP_DIR} (Ctrl-C to stop)")
    built = None
    launched = False
    try:
        while (source / APP_DIR / "Nexus").is_dir():
            current = snapshot(source)
            if current == built:
                time.sleep(POLL_SECONDS)
                continue
            # Agents often write several files in a row: wait until they stop.
            time.sleep(POLL_SECONDS)
            if snapshot(source) != current:
                continue
            built = current
            started = time.monotonic()
            say("Building…")
            if not app.build():
                say("Keeping the last working copy open." if launched else "Waiting for a fix.")
                continue
            app.quit()
            app.install()
            # Reloads stay in the background so they don't take focus. Comment
            # alerts are silent, as every running copy sends its own.
            app.launch("-alertStyle", "silent", background=launched)
            launched = True
            say(f"Running {app.name} ({time.monotonic() - started:.1f}s)")
        say("The worktree is gone; stopping.")
    except KeyboardInterrupt:
        print()
    finally:
        app.quit()


def qa(ref, home):
    commit = git("rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}")
    label = slug(git("rev-parse", "--abbrev-ref", "HEAD") if ref == "HEAD" else ref)
    # In the main checkout, so the build outlives the task's worktree.
    output = main_checkout() / APP_DIR / "build/qa" / label
    source = output / "source"
    app = AppCopy("QA", label, source, output)

    say(f"{app.name}: building {git('log', '-1', '--format=%h %s', commit)}")
    shutil.rmtree(source, ignore_errors=True)
    source.mkdir(parents=True)
    archive = subprocess.Popen(["git", "-C", str(CHECKOUT), "archive", commit], stdout=subprocess.PIPE)
    subprocess.run(["tar", "-x", "-C", str(source)], stdin=archive.stdout, check=True)
    if archive.wait() != 0:
        sys.exit("git archive failed")
    if not app.build():
        sys.exit(1)
    app.quit()
    app.install()
    if home:
        home = Path(home).expanduser().resolve()
        home.mkdir(parents=True, exist_ok=True)
    app.launch(background=True, home=home)
    say(f"Running {app.name}" + (f" with {home} as its home folder" if home else ""))
    print(f"  commit  {commit}\n  app     {app.bundle}\n  source  {source}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("dev").add_argument("worktree", nargs="?", default="")
    qa_parser = commands.add_parser("qa")
    qa_parser.add_argument("ref", nargs="?", default="HEAD")
    qa_parser.add_argument("--home", default="")
    options = parser.parse_args()
    if options.command == "dev":
        signal.signal(signal.SIGTERM, signal.default_int_handler)
        dev(options.worktree)
    else:
        qa(options.ref, options.home)


if __name__ == "__main__":
    main()
