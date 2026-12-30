"""Tests for the price lookup of scripts/role-spend.py."""
import importlib.util
import json
import os
import tempfile
import unittest
from unittest import mock
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "role_spend", Path(__file__).resolve().parents[1] / "scripts/role-spend.py")
role_spend = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(role_spend)


class PriceRowTest(unittest.TestCase):
    def test_a_model_with_its_own_row_is_exact(self):
        # The real case: Fable 5.2 was priced with the Fable 5 row (cache read 1.0, not 0.20).
        self.assertEqual(role_spend.card("claude-fable-5-2", 0), (8, 40, 0.20))
        self.assertIsNone(role_spend.family_row("claude-fable-5-2"))
        # Opus 5.6 was priced with the Opus 5 row, 28% above the cost that a run recorded.
        self.assertEqual(role_spend.card("claude-opus-5-6", 0), (4, 20, 0.20))
        self.assertAlmostEqual(role_spend.cost([("claude-opus-5-6", 6, 33464, 48806, 5121)])[0], 0.3799172)
        self.assertIsNone(role_spend.family_row("claude-haiku-5-5"))
        self.assertIsNone(role_spend.family_row("gpt-5"))

    def test_a_newer_minor_version_names_the_family_row(self):
        self.assertEqual(role_spend.family_row("claude-fable-5-3"), "claude-fable-5")
        self.assertEqual(role_spend.family_row("claude-opus-4-8[1m]"), "claude-opus-4")
        self.assertIsNone(role_spend.family_row("claude-opus-4-20250514"))


class CollectTest(unittest.TestCase):
    """Subagent cache writes cost 1.25x and not 2x, a copied turn counted twice, and workflow agents were missing."""

    def test_the_ttl_the_copy_and_the_workflow_agent(self):
        def turn(mid, short, blocks=1):
            usage = {"input_tokens": 0, "output_tokens": 0, "cache_read_input_tokens": 0,
                     "cache_creation_input_tokens": 1_000_000,
                     "cache_creation": {"ephemeral_5m_input_tokens": 1_000_000 if short else 0}}
            return "".join(json.dumps({"type": "assistant", "timestamp": "2026-12-30T10:00:%02dZ" % (i * 10), "message": {
                "id": mid, "model": "claude-opus-5-6", "usage": usage,
                "content": [{"type": "tool_use", "id": "%s%d" % (mid, i)}]}}) + "\n" for i in range(blocks))

        with tempfile.TemporaryDirectory() as tmp:
            session = Path(tmp) / "projects/p/s1"
            deep = session / "subagents/workflows/wf_1"
            deep.mkdir(parents=True)
            session.with_suffix(".jsonl").write_text(turn("m1", False))
            (session / "subagents/agent-a.jsonl").write_text(turn("m1", False) + turn("m2", True, blocks=3))
            (session / "subagents/agent-a.meta.json").write_text('{"agentType": "fork"}')
            later = json.dumps({"type": "user", "timestamp": "2026-12-30T11:00:00Z", "message": {"content": "next task"}})
            (deep / "agent-b.jsonl").write_text(turn("m3", True, blocks=2) + later + "\n")
            (deep / "agent-b.meta.json").write_text('{"agentType": "Explore"}')
            with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": tmp}):
                roles, runs = role_spend.collect(1)
        price = {name: role_spend.cost(v["turns"])[0] for name, v in roles.items()}
        self.assertEqual(price, {role_spend.MAIN: 8.0, "fork": 5.0, "Explore": 5.0})
        self.assertEqual(roles["fork"]["turns"][0][6], 3, "three calls in one turn")
        worked = {role: seconds for role, _, _, seconds in runs}
        self.assertEqual(worked["Explore"], 10, "the hour before the next message is not work")


if __name__ == "__main__":
    unittest.main()
