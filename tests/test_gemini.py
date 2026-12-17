"""Antigravity 没开时改用 agy 查额度。运行：python3 -m unittest discover tests"""
import json, os, subprocess, sys, tempfile, unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts"))
import common, fetcher

USAGE = json.dumps({"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
    {"name": "Gemini Models", "buckets": [
        {"id": "gemini-weekly", "remaining_fraction": 0.4, "reset_time": "2026-12-20T03:17:39Z"},
        {"id": "gemini-5h", "remaining_fraction": 0.83, "reset_time": "2026-12-17T20:22:56Z"}]},
    {"name": "Claude and GPT models", "buckets": [
        {"id": "3p-weekly", "remaining_fraction": 0, "reset_time": "2026-12-21T17:02:01Z"},
        {"id": "3p-5h", "disabled": True}]}]}}})


def done(out, code=0):
    return subprocess.CompletedProcess([], code, stdout=out, stderr="")


class AgyFallback(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for p in (mock.patch.object(common, "DATA_DIR", tmp.name),
                  mock.patch.object(fetcher, "hub_candidates", return_value=[]),
                  mock.patch.object(fetcher, "find_candidates", return_value=[]),
                  mock.patch.object(fetcher, "find_agy", return_value="/bin/agy", create=True)):
            p.start()
            self.addCleanup(p.stop)
        common.save("gemini.json", {"updated": 1, "quota": {"gemini-weekly": {"remaining_fraction": 0.5}}})

    def fetch(self, **kw):
        with mock.patch.object(fetcher.subprocess, "run", **kw):
            fetcher.fetch_gemini({})
        return common.load("gemini.json")

    def test_app_closed_uses_agy(self):
        d = self.fetch(return_value=done(USAGE))
        self.assertGreater(d["updated"], 1)
        self.assertEqual(d["quota"]["gemini-weekly"]["remaining_fraction"], 0.4)
        self.assertEqual(d["quota"]["gemini-weekly"]["reset_epoch"], 1797736659)
        self.assertEqual(d["quota"]["3p-weekly"]["remaining_fraction"], 0)

    def test_missing_number_is_not_guessed(self):
        self.assertNotIn("3p-5h", self.fetch(return_value=done(USAGE))["quota"])

    def test_disabled_window_is_dropped(self):
        """周额度用完后，5 小时那项标 disabled，但仍带着旧比例，不能当成还能用。"""
        agy = USAGE.replace('"disabled": true', '"disabled": true, "remaining_fraction": 0.41')
        self.assertIn("0.41", agy)
        self.assertNotIn("3p-5h", self.fetch(return_value=done(agy))["quota"])
        local = {"response": {"groups": [{"buckets": [
            {"bucketId": "3p-weekly", "remainingFraction": 0, "resetTime": "2026-12-21T17:02:01Z"},
            {"bucketId": "3p-5h", "remainingFraction": 0.41, "disabled": True}]}]}}
        self.assertEqual(list(fetcher.parse_summary(local)), ["3p-weekly"])

    def test_failures_keep_old_timestamp(self):
        """查不到就不动旧文件的时间，界面据此显示「—」。"""
        for kw in ({"return_value": done("", 1)}, {"return_value": done("Error: not logged in")},
                   {"side_effect": subprocess.TimeoutExpired("agy", 25)}):
            self.assertEqual(self.fetch(**kw)["updated"], 1)


if __name__ == "__main__":
    unittest.main()
