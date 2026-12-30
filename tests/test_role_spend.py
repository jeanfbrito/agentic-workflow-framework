"""Tests for the price lookup of scripts/role-spend.py."""
import importlib.util
import unittest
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


if __name__ == "__main__":
    unittest.main()
