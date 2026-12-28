"""Tests of tools/lab.py and tools/lab_score.py, without TWEX and without a game.   python3 tests/test_lab.py"""
import contextlib
import io
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "tools"))
import lab  # noqa: E402
import lab_score  # noqa: E402


def turn(n, wars=(), allies=(), towns=None, plans=None):
    towns = towns or {"a": 3, "b": 3, "c": 3}
    return {"k": "turn", "turn": n, "rebels": "slave", "wars": [list(p) for p in wars], "allies": [list(p) for p in allies], "watch": {"plans": plans},
            "factions": [{"name": k, "status": 0 if v else 2, "settlementCount": v, "armyCount": 0} for k, v in {**towns, "slave": 1}.items()]}


class Score(unittest.TestCase):
    def test_wars(self):
        ab, bc = ("a", "b"), ("b", "c")
        told = [turn(0, [bc]), turn(1, [bc], [ab]), turn(2, [ab, bc]), turn(3, [bc]), turn(4, [ab, bc]), turn(5, [ab])]
        s = lab_score.score(told)
        self.assertEqual(s["wars_begun"], round(200 / 18, 1))       # a-b twice; b-c was there from the start
        self.assertEqual(s["allies_attacked"], 50.0)
        self.assertEqual(s["short_wars"], 100.0)                    # a-b lasted a turn; nobody knows how long b-c had gone on
        self.assertEqual(s["wars_again"], 50.0)                     # a-b's peace was broken, b-c's holds
        self.assertEqual(s["first_war"], 2)
        self.assertEqual(s["never_took"], 100.0)

    def test_a_destroyed_realm_makes_no_peace(self):
        told = [turn(0), turn(1, [("a", "b")]), turn(2, [], towns={"a": 6, "b": 0, "c": 3})]
        s = lab_score.score(told)
        self.assertIsNone(s["short_wars"])
        self.assertEqual(s["destroyed"], round(100 / 3, 1))
        self.assertEqual(s["largest"], 60.0)

    def test_targets(self):
        def p(t): return f"a,1,{t},500,1;c,3,-,0,5"
        s = lab_score.score([turn(0, plans=p("b")), turn(1, plans=p("b")), turn(2, plans=p("c")), turn(3, plans=p("c"))])
        self.assertEqual(s["target_changes"], 25.0)                 # one in four steps; the first turn doesn't count
        self.assertEqual(s["no_target"], 50.0)
        self.assertIsNone(lab_score.score([turn(0), turn(1, plans="error: no")])["target_changes"])

    def test_towns(self):
        def took(n, a, b): return {"k": "taken", "turn": n, "settlement": "x", "from": a, "to": b}
        s = lab_score.score([turn(0), took(1, "a", "b"), turn(1), took(3, "b", "a"), turn(3), took(4, "a", "slave"), turn(4)])
        self.assertEqual(s["towns_back"], 50.0)
        self.assertEqual(s["towns_taken"], round(200 / 12, 1))      # a revolt is nobody's conquest

    def test_apart_needs_three_runs_that_do_not_overlap(self):
        def runs(*v): return [{k: x for k in lab_score.MEASURES} for x in v]
        self.assertTrue(lab_score.compare({"x": runs(1, 2, 3), "y": runs(4, 5, 6)})[0]["apart"])
        self.assertFalse(lab_score.compare({"x": runs(1, 2, 4), "y": runs(4, 5, 6)})[0]["apart"])
        self.assertFalse(lab_score.compare({"x": runs(1, 2), "y": runs(4, 5)})[0]["apart"])


class Bench(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.tmp = Path(t.name)
        self.mod = self.tmp / "mods" / "copy"
        (self.mod / "data").mkdir(parents=True)
        (self.tmp / "sessions").mkdir()
        env = mock.patch.dict(os.environ, {"TWEX": str(HERE / "fake_twex.py"), "FAKE_TWEX": str(self.tmp / "sessions")})
        env.start()
        self.addCleanup(env.stop)
        self.module = self.mod / "script" / "modules" / "ai2_base_game.nut"

    def lab(self, *words):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = lab.main([str(w) for w in words])
        return code, out.getvalue() + err.getvalue()

    def test_stage_and_unstage(self):
        self.lab("stage", "--mod", self.mod)
        self.assertFalse(self.module.exists())
        self.lab("stage", "--mod", self.mod, "--save")
        self.assertEqual(self.module.read_bytes(), (HERE.parent / "dist" / "ai2_base_game.nut").read_bytes())
        self.lab("unstage", "--mod", self.mod, "--save")
        self.assertFalse(self.module.exists())

    def test_a_file_of_somebody_else_stays(self):
        self.module.parent.mkdir(parents=True)
        self.module.write_text("// mine")
        for words in (["stage", "--save"], ["unstage", "--save"], ["run", "--start", "--turns", 5, "--out", self.tmp / "o"]):
            self.assertEqual(self.lab(words[0], "--mod", self.mod, *words[1:])[0], 2)
        self.assertEqual(self.module.read_text(), "// mine")

    def test_a_steam_folder_has_to_be_named(self):
        mod = self.tmp / "steamapps" / "mods" / "played"
        (mod / "data").mkdir(parents=True)
        self.assertEqual(self.lab("stage", "--mod", mod, "--save")[0], 2)
        self.assertEqual(self.lab("stage", "--mod", mod, "--save", "--live-folder", "played")[0], 0)

    def test_nothing_starts_without_the_word(self):
        code, said = self.lab("run", "--mod", self.mod)
        self.assertEqual(code, 0)
        self.assertIn("Nothing was started", said)
        self.assertEqual(list((self.tmp / "sessions").iterdir()), [])
        self.assertFalse(self.module.exists())

    def test_a_comparison(self):
        out = self.tmp / "out"
        code, said = self.lab("run", "--mod", self.mod, "--turns", 8, "--runs", 3, "--start", "--out", out)
        self.assertEqual(code, 0, said)
        self.assertRegex(said, r"changes of target per 100 realm-turns \| 50\.0 .* \| 0\.0 .* \| yes")
        self.assertFalse(self.module.exists())                      # as it was before
        self.assertEqual(len(list(out.glob("*/live.jsonl"))), 6)
        self.assertEqual((out / "report.md").read_text().strip() in said, True)

    def test_a_broken_run_is_not_counted_and_the_mod_is_put_back(self):
        self.lab("stage", "--mod", self.mod, "--save")
        with mock.patch.dict(os.environ, {"FAKE_TWEX_BREAKS": "1"}):
            code, said = self.lab("run", "--mod", self.mod, "--turns", 8, "--runs", 1, "--start", "--out", self.tmp / "out")
        self.assertEqual(code, 2)
        self.assertIn("The game crashed", said)
        self.assertTrue(self.module.exists())


if __name__ == "__main__":
    unittest.main()
