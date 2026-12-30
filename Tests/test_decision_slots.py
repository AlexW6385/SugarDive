"""Offline checks for the joint decision adapter. No weights required."""
from pathlib import Path
import runpy
import sys
import unittest

scripts = Path(__file__).resolve().parents[1] / "Scripts"
sys.path.insert(0, str(scripts))
from decision_slots import Slots

driver = runpy.run_path(str(scripts / "deciders"))


class FakeWorker:
    calls = 0

    def run(self, state, questions, preload):
        self.calls += 1
        assert not preload
        self.questions = dict(questions)
        return {key: next((v for v in options if v.startswith("click - ")), options[-1])
                for key, options in questions}


class TestSlots(unittest.TestCase):
    def test_one_call_selects_both_action_and_target(self):
        worker = FakeWorker()
        state = dict(words="click Save", digits="click Save", screen="", history=[], apps=[],
                     targets=["Cancel", "Save"], fields=[], actions=list(driver["HELP"]))
        self.assertEqual(driver["decide"](state, worker, expanded=True), "click Save")
        self.assertEqual(worker.calls, 1)
        self.assertEqual(len(next(iter(worker.questions.values()))), 47)

    def test_query_and_extra_are_never_preloaded(self):
        worker = object.__new__(Slots)
        worker.encode = lambda text: list(text.encode())
        worker.labels = list("AB")
        worker.screen = "Finder"
        questions = [("Which action?", ["click", "key"]), ("Which key?", ["F", "G"])]
        for layout in ["state", "schema"]:
            worker.layout = layout
            x = dict(screen="Finder", history=[], words="")
            prefix, _, _ = worker.render(x, questions)
            x.update(screen="Finder extra hint", words="press F")
            again, suffix, slots = worker.render(x, questions)
            self.assertEqual(again, prefix)
            self.assertNotIn(b"press F", bytes(prefix))
            self.assertIn(b"extra hint", bytes(suffix))
            self.assertIn(b"press F", bytes(suffix))
            self.assertEqual(len(slots), 2)
            for i, slot in enumerate(slots, 1):
                self.assertTrue(bytes(suffix[:slot+1]).endswith(f"Answer {i}: (".encode()))
            self.assertEqual(b"Question 1" in bytes(prefix), layout == "schema")


if __name__ == "__main__":
    unittest.main()
