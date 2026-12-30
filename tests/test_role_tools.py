import glob
import os
import re
import unittest

AGENTS = os.path.join(os.path.dirname(__file__), "..", "agents", "*.md")


class RoleToolsTest(unittest.TestCase):
    def test_only_the_researcher_has_a_context_mode_tool(self):
        # context-mode cuts the long results of an agent that has one of its tools, and leaves the others whole.
        # In 30 days it cut 59 results of the finder, and none in 435 runs of the roles without such a tool.
        roles = [os.path.basename(path)[:-3] for path in glob.glob(AGENTS)
                 if "context-mode" in re.search(r"^tools: (.*)$", open(path, encoding="utf-8").read(), re.M).group(1)]
        self.assertEqual(roles, ["researcher"], "remove the context-mode tool from the role: its results would be cut")


if __name__ == "__main__":
    unittest.main()
