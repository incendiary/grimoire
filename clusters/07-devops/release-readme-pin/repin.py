#!/usr/bin/env python3
"""Filter stdin to stdout, moving main/master/vX.Y.Z refs to VERSION where they belong to this repo.

Usage: repin.py VERSION ORIGIN_URL < README.md
"""
import re
import sys

version, url = sys.argv[1], sys.argv[2]
slug = "/".join(re.sub(r"(\.git)?/?$", "", url).replace(":", "/").split("/")[-2:])
names_repo = re.compile(rf"(?<![\w.-]){re.escape(slug)}(?:\.git)?(?![\w-]|\.\w)", re.I)
IDS = r"[\w-]+(?:\.[\w-]+)*"  # dot-separated identifiers of a -pre or +build suffix
REF = rf"(?:main|master|v\d+\.\d+\.\d+(?:-{IDS})?(?:\+{IDS})?)(?![\w/+-]|\.\w)"
at_ref = re.compile(rf"@({REF})")
branch_ref = re.compile(rf"((?:-b|checkout) ){REF}")
follow_on = re.compile(r"\s*git (?:checkout|switch) ")
change_dir = re.compile(rf"\s*cd (?:\./)?{re.escape(slug.split('/')[-1])}/?\s*$", re.I)


def pin(line):
    if not names_repo.search(line):
        return line
    # owner/repo@ref: the word holding the ref must name this repo. Splitting keeps this linear.
    bits = at_ref.split(line)  # [text, ref, text, ref, ..., text]
    for i in range(1, len(bits), 2):
        before = bits[i - 1]
        if before and not before[-1].isspace() and names_repo.search(before.split()[-1]):
            bits[i] = version
    line = bits[0] + "".join(f"@{bits[i]}{bits[i + 1]}" for i in range(1, len(bits), 2))
    # -b ref, checkout ref: the command names this repo, or is a git checkout/switch reached
    # from one that does through nothing but "cd <repo>". When unsure, leave the ref alone.
    parts = re.split(r"(&&|\|\||;|\|)", line)
    here = False
    for i in range(0, len(parts), 2):
        part = parts[i]
        if names_repo.search(part):
            here = True
        elif not (here and (follow_on.match(part) or change_dir.match(part))):
            here = False
        if here:
            parts[i] = branch_ref.sub(lambda m: m[1] + version, part)
    return "".join(parts)


for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding="utf-8", errors="surrogateescape", newline="")
for line in sys.stdin:
    sys.stdout.write(pin(line))
