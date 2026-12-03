"""Check profile selection through the standalone comparison command."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[1] / "compare.swift"
COMMAND = ["xcrun", "--sdk", "macosx", "swift", str(RUNNER)]
WALL, CPU, INSTRUCTIONS, MALLOC = "Time (wall clock)", "Time (total CPU)", "Instructions", "Malloc (total)"


def write_results(directory, profile, metrics, run_profile=None, repeats=2):
    workload = "public/HFlow/profile-test"
    row = {
        "benchmark": workload,
        "secondaryMetrics": {
            name: {"score": 1, "scorePercentiles": {"50.0": 1}, "scoreUnit": "count" if name in (INSTRUCTIONS, MALLOC) else "ns"}
            for name in metrics
        },
    }
    manifest = dict.fromkeys(("baseline", "candidate", "repositoryHEAD", "compiler", "sdk", "operatingSystem", "filter"), "fixture")
    manifest.update(quick=True, expected=[workload], profiles=[profile], sourceHashes={}, runs=[])
    for index in range(repeats):
        for variant in (("baseline", "candidate") if index % 2 == 0 else ("candidate", "baseline")):
            prefix = f"run{len(manifest['runs'])}"
            manifest["runs"].append(dict(profile=run_profile or profile, variant=variant, index=index, prefix=prefix, thermalState=0))
            (directory / f"{prefix}.jmh.json").write_text(json.dumps([row]))
    (directory / "manifest.json").write_text(json.dumps(manifest))
    return manifest


class BenchmarkProfileTests(unittest.TestCase):
    def test_command_line_rejects_unknown_name(self):
        result = subprocess.run([*COMMAND, "--profile", "typo"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unknown profile typo", result.stderr)

    def test_saved_results(self):
        cases = [
            # Profile, exported metrics, expected report metrics or error message.
            ("timing", [WALL, CPU, INSTRUCTIONS], [WALL, CPU, INSTRUCTIONS]),
            ("latency", [WALL, CPU], [WALL, CPU]),
            ("allocations", [WALL, MALLOC], [MALLOC]),
            ("all", [WALL, CPU, INSTRUCTIONS, MALLOC], [WALL, CPU, INSTRUCTIONS, MALLOC]),
            ("timing", [WALL, CPU], "Missing/invalid Instructions"),
            ("latency", [WALL, CPU, MALLOC], "unexpectedly enabled allocation instrumentation"),
            ("typo", [WALL, CPU, INSTRUCTIONS, MALLOC], "Unknown profile typo"),
        ]
        for profile, exported, expected in cases:
            with self.subTest(profile=profile, exported=exported), tempfile.TemporaryDirectory() as tmp:
                directory = Path(tmp)
                write_results(directory, profile, exported)
                result = subprocess.run([*COMMAND, "--summarize", directory], capture_output=True, text=True)
                report = directory / "report.json"
                if isinstance(expected, str):
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(expected, result.stderr)
                    self.assertFalse(report.exists())
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual([row["metric"] for row in json.loads(report.read_text())], expected)

    def test_saved_run_must_use_declared_profile(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            write_results(directory, "latency", [WALL, CPU, INSTRUCTIONS, MALLOC], run_profile="typo")
            result = subprocess.run([*COMMAND, "--summarize", directory], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Run profiles differ", result.stderr)

    def test_equal_metrics_from_three_distinct_repeats_are_valid(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            manifest = write_results(directory, "latency", [WALL, CPU], repeats=3)
            manifest["repeats"] = 3
            (directory / "manifest.json").write_text(json.dumps(manifest))
            result = subprocess.run([*COMMAND, "--summarize", directory], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            for row in json.loads((directory / "report.json").read_text()):
                self.assertEqual(row["baselineRepeatSpreadPercent"], 0)
                self.assertEqual(row["candidateRepeatSpreadPercent"], 0)

    def test_raw_results_must_be_independent(self):
        for alias in ("same prefix", "symlink", "hard link"):
            with self.subTest(alias=alias), tempfile.TemporaryDirectory() as tmp:
                directory = Path(tmp)
                manifest = write_results(directory, "latency", [WALL, CPU])
                if alias == "same prefix":
                    for run in manifest["runs"][1:]:
                        (directory / (run["prefix"] + ".jmh.json")).unlink()
                        run["prefix"] = "run0"
                    (directory / "manifest.json").write_text(json.dumps(manifest))
                else:
                    original = directory / "run0.jmh.json"
                    duplicate = directory / "run3.jmh.json"
                    duplicate.unlink()
                    if alias == "symlink":
                        duplicate.symlink_to(original)
                    else:
                        os.link(original, duplicate)
                for name in ("report.json", "report.md", "report.csv"):
                    (directory / name).write_text("stale report")
                result = subprocess.run([*COMMAND, "--summarize", directory], capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Reused raw result", result.stderr)
                self.assertFalse(list(directory.glob("report.*")))

    def test_saved_runs_must_match_the_mirrored_schedule(self):
        for defect in ("duplicate slot", "missing repeat", "unknown variant", "wrong order"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as tmp:
                directory = Path(tmp)
                manifest = write_results(directory, "latency", [WALL, CPU], repeats=3)
                manifest["repeats"] = 3
                runs = manifest["runs"]
                if defect == "duplicate slot":
                    runs[3]["index"] = 0
                elif defect == "missing repeat":
                    del runs[-2:]
                elif defect == "unknown variant":
                    runs[1]["variant"] = "other"
                else:
                    runs[2], runs[3] = runs[3], runs[2]
                (directory / "manifest.json").write_text(json.dumps(manifest))
                result = subprocess.run([*COMMAND, "--summarize", directory], capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("mirrored", result.stderr)
                self.assertFalse((directory / "report.json").exists())


if __name__ == "__main__":
    unittest.main()
