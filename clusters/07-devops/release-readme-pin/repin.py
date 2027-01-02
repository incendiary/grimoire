#!/usr/bin/env python3
"""Filter stdin to stdout, moving main/master/vX.Y.Z refs to VERSION on lines that name this repo.

Usage: repin.py VERSION ORIGIN_URL < README.md
"""
import re
import sys

version, url = sys.argv[1], sys.argv[2]
slug = "/".join(re.sub(r"(\.git)?/?$", "", url).replace(":", "/").split("/")[-2:])
names_repo = re.compile(rf"(?<![\w.-]){re.escape(slug)}(?:\.git)?(?![\w-]|\.\w)", re.I)
ref = re.compile(r"(@|(?:-b|checkout) )(?:main|master|v\d+\.\d+\.\d+)(?![\w/-]|\.\w)")
for stream in (sys.stdin, sys.stdout):
    stream.reconfigure(encoding="utf-8", errors="surrogateescape", newline="")
for line in sys.stdin:
    sys.stdout.write(ref.sub(lambda m: m[1] + version, line) if names_repo.search(line) else line)
