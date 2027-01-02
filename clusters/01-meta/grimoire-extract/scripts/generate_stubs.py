#!/usr/bin/env python3
"""
generate_stubs.py

Reads the JSON output from extract_patterns.py and writes SKILL.md stubs
into the configured output directory. Each stub is a draft for the user
to review and promote to ~/.claude/skills/ when ready.

Usage:
    python3 extract_patterns.py | python3 generate_stubs.py
    python3 generate_stubs.py --input patterns.json --output-dir ~/.claude/proposed-skills
"""

from __future__ import annotations

import argparse

REVIEW_THRESHOLD = 20
import json
import re
import sys
from pathlib import Path
from datetime import datetime

STUB_TEMPLATE = """\
---
name: {skill_name}
description: "{description}"
---
# {skill_name}

> **Status:** PROPOSED — review before promoting to ~/.claude/skills/
> **Generated:** {date}
> **Source pattern:** {pattern_type} (detected {count}x{recurrence})
> **Confidence:** {confidence}

## Description
{purpose}

Invoke when: <!-- TODO: fill in specific trigger conditions -->

## Context needed
{context_items}

## What to do
<!-- TODO: expand with specific instructions based on your actual workflow -->

1. Load this skill at the start of any session where the following apply:
{context_items}

2. Apply these constraints throughout:
<!-- TODO: list the specific rules this skill enforces -->

## Gotchas
{gotchas}

## Suggested scripts
{scripts}

## Evidence from originating session
The following patterns triggered this stub:
{evidence}

## Promotion checklist
Before moving to ~/.claude/skills/{skill_name}/:
- [ ] Expand "What to do" with specific, tested instructions
- [ ] Fill in the trigger description so Claude knows when to invoke this
- [ ] Add a config.json if this skill needs user-provided settings
- [ ] Add any scripts referenced above
- [ ] Test on one real session before sharing
"""


def format_list(items: list[str], bullet: str = "- ") -> str:
    if not items:
        return f"{bullet}<!-- TODO -->"
    return "\n".join(f"{bullet}{item}" for item in items)


def slugify(name: str) -> str:
    """Ensure skill name is valid kebab-case. The model picks it, so it must not hold a path."""
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "unnamed-skill"


def write_stub(pattern: dict, output_dir: Path) -> Path | None:
    """Write a stub and return its path, or None if one already exists."""
    skill_name = slugify(pattern.get("proposed_skill_name", "unnamed-skill"))
    skill_dir = output_dir / skill_name
    skill_dir.mkdir(parents=True, exist_ok=True)

    stub_path = skill_dir / "SKILL.md"
    # Never overwrite: the stub may have been edited by hand
    if stub_path.exists():
        print(f"  SKIP: {stub_path} exists; pattern not written: {pattern.get('summary', '')}",
              file=sys.stderr)
        return None

    occurring_sessions = pattern.get("occurring_sessions")
    if occurring_sessions and occurring_sessions > 1:
        distinct_projects = pattern.get("distinct_projects", 1)
        project_note = "1 project" if distinct_projects == 1 else f"{distinct_projects} projects"
        recurrence = f", recurred across {occurring_sessions} sessions ({project_note})"
    else:
        recurrence = ""
    confidence = pattern.get("confidence")
    confidence_str = f"{confidence:.2f}" if isinstance(confidence, (int, float)) else "not scored"

    # One line, no quotes or backslashes, and within the length check-frontmatter.sh allows
    purpose = " ".join(str(pattern.get("proposed_skill_purpose", "")).split())
    purpose = re.sub(r'["\\]', "", purpose)[:900]

    content = STUB_TEMPLATE.format(
        skill_name=skill_name,
        description=f"Proposed skill, not yet reviewed. {purpose} Use when: to be filled in before promotion.",
        date=datetime.now().strftime("%Y-%m-%d"),
        pattern_type=pattern.get("type", "unknown"),
        count=pattern.get("count", "?"),
        recurrence=recurrence,
        confidence=confidence_str,
        purpose=pattern.get("proposed_skill_purpose", "<!-- TODO: describe what this skill prevents -->"),
        context_items=format_list(pattern.get("context_needed", [])),
        gotchas=format_list(pattern.get("gotchas", ["None identified yet — add as you encounter them"])),
        scripts=format_list(
            [f"`{s}`" for s in pattern.get("suggested_scripts", [])],
            bullet="- "
        ) if pattern.get("suggested_scripts") else "- None suggested — add scripts as patterns become clear",
        evidence=format_list(
            [f'"{e}"' for e in pattern.get("evidence", [])],
            bullet="- "
        ),
    )

    stub_path.write_text(content)
    return stub_path


def write_session_summary(result: dict, output_dir: Path, written: int = 0):
    """Write a top-level summary of the session analysis."""
    stats = result.get("session_stats", {})
    patterns = result.get("patterns", [])
    low_conf = result.get("low_confidence", [])

    lines = [
        f"# Session Skill Extraction Summary",
        f"",
        f"Generated: {datetime.now().strftime('%Y-%m-%d %H:%M')}",
        f"",
        f"## Session stats",
        f"- Turns: {stats.get('turns', '?')}",
        f"- Project: {stats.get('dominant_project', 'unknown')}",
        f"- Themes: {', '.join(stats.get('session_themes', [])) or 'none identified'}",
        f"",
        f"## Patterns above threshold ({written} stubs generated)",
    ]
    for p in patterns:
        lines.append(f"- `{p.get('proposed_skill_name', '?')}` ({p.get('type', '?')}, {p.get('count', '?')}x): {p.get('summary', '')}")

    lines += ["", f"## Low confidence (occurred once, no stub generated)"]
    if low_conf:
        for l in low_conf:
            lines.append(f"- [{l.get('type', '?')}] {l.get('summary', '')}")
    else:
        lines.append("- None")

    lines += ["", "## Next steps", "1. Review each stub in this directory", "2. Expand TODO sections", "3. Promote to ~/.claude/skills/<name>/ when ready"]

    summary_path = output_dir / "_extraction-summary.md"
    summary_path.write_text("\n".join(lines))
    return summary_path


def main():
    parser = argparse.ArgumentParser(description="Generate SKILL.md stubs from detected patterns")
    parser.add_argument("--input", type=Path, help="JSON input file (default: stdin)")
    parser.add_argument("--output-dir", type=Path,
                        help="Directory to write stubs into (default: output_dir in config.json)")
    args = parser.parse_args()

    raw = args.input.read_text() if args.input else sys.stdin.read()
    if not raw.strip():  # the pipeline's exit status is this script's, so pass the failure on
        print("ERROR: no input from extract_patterns.py; see its messages above.", file=sys.stderr)
        sys.exit(1)
    result = json.loads(raw)
    if not result:  # no session was long enough to analyse
        return

    config_file = Path(__file__).resolve().parent.parent / "config.json"
    config = json.loads(config_file.read_text()) if config_file.exists() else {}
    output_dir = (args.output_dir or Path(config.get("output_dir", "~/.claude/proposed-skills"))).expanduser()
    output_dir.mkdir(parents=True, exist_ok=True)

    queued = [d for d in output_dir.iterdir() if d.is_dir()]
    if len(queued) >= REVIEW_THRESHOLD:
        print(f"REVIEW DUE: {len(queued)} stubs queued in {output_dir}; review them with the "
              "owner before generating more.", file=sys.stderr)
        return

    patterns = result.get("patterns", [])
    if not patterns:
        print("No patterns above threshold. Nothing to generate.", file=sys.stderr)
        summary = write_session_summary(result, output_dir)
        print(f"Summary written to: {summary}")
        sys.exit(0)

    print(f"Generating {len(patterns)} stub(s) in {output_dir}", file=sys.stderr)

    taken: set[str] = set()
    written = 0
    for pattern in patterns:
        base = name = slugify(pattern.get("proposed_skill_name", "unnamed-skill"))
        n = 2
        while name in taken:  # two patterns, one slug: keep both
            name, n = f"{base}-{n}", n + 1
        taken.add(name)
        stub_path = write_stub({**pattern, "proposed_skill_name": name}, output_dir)
        if stub_path:
            written += 1
            print(f"  WROTE: {stub_path}")

    summary_path = write_session_summary(result, output_dir, written)
    print(f"  SUMMARY: {summary_path}")


if __name__ == "__main__":
    main()
