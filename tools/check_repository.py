#!/usr/bin/env python3
"""Check the Git index for accidental exports and broken local documentation."""

import hashlib
import posixpath
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
WRAPPER = "picflow/android/gradle/wrapper/gradle-wrapper.jar"
WRAPPER_SHA256 = "ed2c26eba7cfb93cc2b7785d05e534f07b5b48b5e7fc941921cd098628abca58"
# Sentinels exercise nested paths as well as the repository root.
PRIVATE_PATHS = {
    ".env",
    "source_dataset/samples.json",
    "private-data/pages/1.html",
    "picflow/fixtures/pages.jsonl",
    "picflow/assets/subscriptions/catalog.xml",
    "picflow/android/key.properties",
    "picflow/android/local.properties",
    "picflow/android/app/release.jks",
    "picflow/library.json",
    "picflow/library.json.seen",
    "picflow/subscriptions-v2.json",
    "picflow/read-reports.json",
    "picflow/domains/previous-domains.partial.txt",
    "picflow/domains/active-domains.txt",
    "picflow/domains/imported-domains.txt",
    "picflow/build/check.apk",
}
SIGNS = {
    "local home directory": r"/(?:Users|home)/[^/\s]+/|[A-Za-z]:\\Users\\[^\\]+\\",
    "private key": r"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "access credential": r"(?:github_pat_|gh[pousr]_)[A-Za-z0-9_]{20,}",
    "cloud key": r"\b(?:AKIA[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{35})\b",
    "embedded password": r"https?://[^/?#\s:@]+:[^/?#\s@]+@",
}
RULES = {label: re.compile(pattern) for label, pattern in SIGNS.items()}
EXAMPLE_URL = re.compile(r"""https?://([a-zA-Z0-9.-]+)(?=[:/"'?>#\s]|$)""")
LOCAL_LINK = re.compile(r"""(?:\]\(|(?:src|href)=["'])([^)"'\s]+)""")
EXAMPLES = ("example.org", "example.net", "example.com", "example", "test",
            "invalid", "localhost", "schema.org")


def git(*args, data=None):
    return subprocess.check_output(["git", *args], cwd=ROOT, input=data)


def names(raw):
    return set(raw.decode("utf-8").rstrip("\0").split("\0")) - {""}


def staged_files():
    """Read each indexed blob, even if the working file has since changed."""
    entries = git("ls-files", "--stage", "-z").rstrip(b"\0").split(b"\0")
    with subprocess.Popen(["git", "cat-file", "--batch"], cwd=ROOT,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as reader:
        for line in entries:
            if not line:
                continue
            header, path = line.split(b"\t", 1)
            mode, oid, stage = header.split()
            if mode not in (b"100644", b"100755") or stage != b"0":
                raise ValueError("Expected a regular, resolved file in the index")
            reader.stdin.write(oid + b"\n")
            reader.stdin.flush()
            _, kind, length = reader.stdout.readline().split()
            if kind != b"blob":
                raise ValueError("Expected a Git blob")
            body = reader.stdout.read(int(length))
            if reader.stdout.read(1) != b"\n":
                raise ValueError("Could not read the complete Git object")
            yield path.decode("utf-8"), body
        reader.stdin.close()


def check_text(path, text, paths):
    for label, pattern in RULES.items():
        if pattern.search(text):
            yield label
    if path.startswith("picflow/test/") and path.endswith(".dart"):
        for match in EXAMPLE_URL.finditer(text):
            host = match.group(1).lower()
            if not any(host == name or host.endswith("." + name) for name in EXAMPLES):
                yield "use a reserved example hostname in tests"
                break
    if path.endswith((".md", ".html")):
        for target in LOCAL_LINK.findall(text):
            if target.startswith(("#", "data:", "mailto:", "https://", "http://")):
                continue
            rel = unquote(urlsplit(target).path)
            resolved = posixpath.normpath(posixpath.join(posixpath.dirname(path), rel))
            if resolved not in paths and not any(p.startswith(resolved + "/") for p in paths):
                yield "broken relative file link"


def main():
    problems = []
    indexed = names(git("ls-files", "-z"))
    if not indexed:
        sys.exit("Stage the files to check first.")
    for path in names(git("ls-files", "-ci", "--exclude-per-directory=.gitignore", "-z")):
        problems.append((path, "tracked file matches a repository ignore rule"))
    probes = ("\0".join(sorted(PRIVATE_PATHS)) + "\0").encode()
    matched = subprocess.run(
        ["git", "-c", "core.excludesFile=/dev/null", "check-ignore", "--no-index",
         "--stdin", "-z"], cwd=ROOT, input=probes, stdout=subprocess.PIPE, check=False)
    for path in sorted(PRIVATE_PATHS - names(matched.stdout)):
        problems.append((path, "missing ignore rule"))
    for required in ("LICENSE", "README.md", "CONTRIBUTING.md", "SECURITY.md",
                     "picflow/pubspec.lock", WRAPPER):
        if required not in indexed:
            problems.append((required, "missing required file"))
    for path, data in staged_files():
        if path == WRAPPER:
            if hashlib.sha256(data).hexdigest() != WRAPPER_SHA256:
                problems.append((path, "unexpected Gradle wrapper checksum"))
        elif path.endswith((".png", ".ico")):
            if not data.startswith((b"\x89PNG\r\n\x1a\n", b"\0\0\1\0")):
                problems.append((path, "unexpected image format"))
        else:
            try:
                text = data.decode("utf-8")
            except UnicodeDecodeError:
                problems.append((path, "unexpected binary file"))
                continue
            if "\0" in text:
                problems.append((path, "unexpected binary content"))
            problems.extend((path, reason) for reason in check_text(path, text, indexed))
    for path, reason in problems:
        # Do not print the matching text or any credential value.
        print(f"{path}: {reason}", file=sys.stderr)
    if problems:
        sys.exit(1)
    print(f"Checked {len(indexed)} indexed files and {len(PRIVATE_PATHS)} private paths.")


if __name__ == "__main__":
    main()
