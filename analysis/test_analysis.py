"""Model and trace checks that run without a measurement machine."""

from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import offset_sim
from import_results import install
from report import c, collisions, rta


class AnalysisTests(unittest.TestCase):
    def test_independent_response_times_ms(self):
        cases = {
            "nominal (H&G Table 3)": [19.345, 26.470, 30.051],
            "factor 55 (H&G Table 6)": [482.609, 794.949, 993.593],
        }
        for name, expected in cases.items():
            with self.subTest(case=name):
                rows = rta.rta(rta.CASES[name])
                self.assertEqual([round(row[3], 3) for row in rows[1:]], expected)

    def test_reader_at_table_15_load(self):
        costs = offset_sim.WCET_SETS["T15 offset max"]
        for pattern, maximum, misses in [("code", 1.492741, 2), ("paper", 0.497844, 0)]:
            with self.subTest(pattern=pattern):
                jobs = offset_sim.simulate(costs, pattern, 30)
                self.assertAlmostEqual(max(f - r for r, f in jobs["ALR"]), maximum)
                self.assertEqual(offset_sim.misses(jobs)["ALR"], misses)

    def test_reader_deadline_starts_at_its_own_release(self):
        # The two requests are sequential calls in the same producer job.
        jobs = {
            "RP": [{"seq": 12, "start": 10, "end": 40, "cpu": 20}],
            "OCP": [{"release": 25, "cpu": 5}],
            "ALR": [{"release": 30, "end": 1_000_000_030, "cpu": 10}],
        }
        self.assertEqual(list(collisions(jobs))[0][-1], 0)
        jobs["ALR"][0]["end"] += 1
        self.assertEqual(list(collisions(jobs))[0][-1], 1)
        jobs["OCP"][0]["release"] = 41
        self.assertEqual(list(collisions(jobs)), [])

    def test_campaign_pairs_the_languages(self):
        runs = list(c.matrix(quick=False))
        self.assertEqual(len(set(runs)), 48)
        self.assertEqual(sum(run[2] == "T3" for run in runs), 8)
        ada = [run[1:] for run in runs if run[0] == "ada"]
        cpp = [run[1:] for run in runs if run[0] == "cpp"]
        self.assertCountEqual(ada, cpp)

    def test_rehearsal_cannot_populate_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = root / "experiments"
            data.mkdir()
            (data / "mode").write_text("HOST")
            (root / "mode").write_text("rehearsal")
            with self.assertRaisesRegex(ValueError, "Dedicated host"):
                install(data, root)
            self.assertFalse((root / "results.tex").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
