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
print("PASS")
