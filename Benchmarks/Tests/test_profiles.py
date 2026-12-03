"""Check profile selection through the standalone comparison command."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[1] / "compare.swift"
COMMAND = ["xcrun", "--sdk", "macosx", "swift", str(RUNNER)]
WALL, CPU, INSTRUCTIONS, MALLOC = "Time (wall clock)", "Time (total CPU)", "Instructions", "Malloc (total)"


def write_results(directory, profile, metrics, run_profile=None):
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
    for i, variant in enumerate(("baseline", "candidate", "candidate", "baseline")):
        prefix = f"run{i}"
        manifest["runs"].append(dict(profile=run_profile or profile, variant=variant, index=i // 2, prefix=prefix, thermalState=0))
        (directory / f"{prefix}.jmh.json").write_text(json.dumps([row]))
    (directory / "manifest.json").write_text(json.dumps(manifest))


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


if __name__ == "__main__":
    unittest.main()
