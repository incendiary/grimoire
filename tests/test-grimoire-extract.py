#!/usr/bin/env python3
"""grimoire-extract treats transcripts, and the names a model derives from them, as untrusted."""
import sys
import tempfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent.parent / "clusters/01-meta/grimoire-extract/scripts"))
sys.dont_write_bytecode = True
import extract_patterns
import generate_stubs

with tempfile.TemporaryDirectory() as tmp:
    out = Path(tmp).resolve() / "proposed"
    for name in ("../skills/evil", "/etc/evil", "..", "My_Skill"):
        stub = generate_stubs.write_stub({"proposed_skill_name": name}, out).resolve()
        assert stub.parent.parent == out, f"{name!r} escaped to {stub}"
    assert (out / "my-skill" / "SKILL.md").exists()

done = mock.Mock(returncode=0, stdout="{}", stderr="")
with mock.patch("shutil.which", return_value="claude"), mock.patch("subprocess.run", return_value=done) as run:
    extract_patterns.detect_patterns("SENTINEL", "some-model")
argv = run.call_args.args[0]
assert "SENTINEL" not in " ".join(argv), "transcript is in the process arguments"
assert "SENTINEL" in run.call_args.kwargs["input"]
assert argv[argv.index("--tools") + 1] == "", "tools are not disabled"
assert "--strict-mcp-config" in argv, "MCP servers are not disabled"
# One bad session must not lose the others; tool results are not turns.
import io
import json
import shutil
import subprocess

assert extract_patterns.extract_turns(
    [{"type": "user", "message": {"content": [{"type": "tool_result", "content": "x"}]}}]
) == [], "a tool result counted as a turn"
assert "--no-session-persistence" in argv, "its own sessions would be analysed next time"

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    for name in ("bad", "good"):
        (tmp / f"{name}.jsonl").write_text(
            json.dumps({"type": "user", "message": {"content": name}}) + "\n")
    replies = lambda *a, **k: mock.Mock(
        returncode=int("[USER]: bad" in k["input"]), stderr="boom",
        stdout='{"patterns": [{"proposed_skill_name": "kept", "count": 5}]}')
    out = io.StringIO()
    args = ["x", "--project-dir", str(tmp), "--sessions", "2", "--min-turns", "1",
            "--config", str(tmp / "none")]
    with mock.patch("shutil.which", return_value="claude"), mock.patch("subprocess.run", side_effect=replies), \
            mock.patch("sys.argv", args), mock.patch("sys.stdout", out), mock.patch("sys.stderr", io.StringIO()):
        extract_patterns.main()
    assert [p["proposed_skill_name"] for p in json.loads(out.getvalue())["patterns"]] == ["kept"]

    # Empty input (nothing to analyse) is not a crash.
    script = generate_stubs.__file__
    proposed = tmp / "proposed"
    done = subprocess.run([sys.executable, script, "--output-dir", str(proposed)], input="", text=True,
                          capture_output=True, env={"PYTHONDONTWRITEBYTECODE": "1", "HOME": str(tmp)})
    assert done.returncode == 1, "a failed extraction looked like success"
    done = subprocess.run([sys.executable, script, "--output-dir", str(proposed)], input="{}", text=True,
                          capture_output=True, env={"PYTHONDONTWRITEBYTECODE": "1", "HOME": str(tmp)})
    assert done.returncode == 0, done.stderr

    # Two names with one slug are both kept; a skipped stub is not reported as written.
    twins = json.dumps({"patterns": [{"proposed_skill_name": "a b"}, {"proposed_skill_name": "a-b"}]})
    for expected in (2, 0):
        done = subprocess.run([sys.executable, script, "--output-dir", str(tmp / "twins")], input=twins, text=True,
                              check=True, capture_output=True, env={"PYTHONDONTWRITEBYTECODE": "1", "HOME": str(tmp)})
        assert done.stdout.count("WROTE:") == expected, done.stdout
        assert f"({expected} stubs generated)" in (tmp / "twins" / "_extraction-summary.md").read_text()
    assert (tmp / "twins" / "a-b-2" / "SKILL.md").exists()

    # Stubs pass the frontmatter check, and a hand edit survives a rerun.
    pattern = {"proposed_skill_name": "my-stub", "proposed_skill_purpose": 'Stops "quoted"\nmistakes'}
    stub = generate_stubs.write_stub(pattern, proposed)
    check = Path(__file__).parent.parent / "scripts/check-frontmatter.sh"
    result = subprocess.run(["bash", str(check), str(stub)], capture_output=True, text=True)
    assert result.returncode == 0, result.stdout
    stub.write_text(stub.read_text() + "hand edit\n")
    generate_stubs.write_stub(pattern, proposed)
    assert stub.read_text().endswith("hand edit\n"), "hand edit overwritten"

    # output_dir comes from config.json.
    skill = tmp / "skill"
    (skill / "scripts").mkdir(parents=True)
    shutil.copy(script, skill / "scripts")
    (skill / "config.json").write_text(json.dumps({"output_dir": str(tmp / "configured")}))
    subprocess.run([sys.executable, str(skill / "scripts/generate_stubs.py")], input='{"patterns": []}',
                   text=True, check=True, capture_output=True, env={"HOME": str(tmp)})
    assert (tmp / "configured" / "_extraction-summary.md").exists(), "output_dir ignored"
print("PASS")
