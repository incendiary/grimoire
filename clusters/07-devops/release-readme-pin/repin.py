#!/usr/bin/env python3
"""Filter stdin to stdout, moving main/master/vX.Y.Z refs to VERSION where they belong to this repo.

Usage: repin.py VERSION ORIGIN_URL < README.md
"""
import re
import sys

version, url = sys.argv[1], sys.argv[2]
slug = "/".join(re.sub(r"(\.git)?/?$", "", url).replace(":", "/").split("/")[-2:])
names_repo = re.compile(rf"(?<![\w.-]){re.escape(slug)}(?:\.git)?(?![\w-]|\.\w)", re.I)
REF = r"(?:main|master|v\d+\.\d+\.\d+(?:[-+][\w-]+(?:\.[\w-]+)*)?)(?![\w/+-]|\.\w)"
at_ref = re.compile(rf"(\S*?)@({REF})")
branch_ref = re.compile(rf"((?:-b|checkout) ){REF}")


def pin(line):
    # owner/repo@ref: the word holding the ref must name this repo
    line = at_ref.sub(lambda m: f"{m[1]}@{version if names_repo.search(m[1]) else m[2]}", line)
    # -b ref, checkout ref: its command names this repo, or names no URL and an earlier one did
    parts = re.split(r"(&&|\|\||;|\|)", line)
    seen = False
    for i, part in enumerate(parts):
        named = bool(names_repo.search(part))
        if named or (seen and "://" not in part and "git@" not in part):
            parts[i] = branch_ref.sub(lambda m: m[1] + version, part)
        seen = seen or named
    return "".join(parts)


for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding="utf-8", errors="surrogateescape", newline="")
for line in sys.stdin:
    sys.stdout.write(pin(line))
