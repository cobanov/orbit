# /// script
# dependencies = ["pyjwt", "cryptography", "pillow"]
# ///
"""Offline tests for App Store writes. Run with uv run tools/test_store.py."""
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import store


def screenshot(identifier, digest):
    return {"id": identifier, "attributes": {
        "sourceFileChecksum": digest, "assetDeliveryState": {"state": "COMPLETE"}}}


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.api = self.enterContext(patch.object(store, "api"))

    def test_unknown_or_missing_action_never_connects(self):
        for args in ([], ["status"], ["shots"], ["build", "typo"]):
            with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                store.main(args)
        self.api.assert_not_called()

    def test_preserves_contact(self):
        fields = ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")
        self.api.return_value = {"data": {"id": "ours", "attributes": dict.fromkeys(fields, "existing")}}
        store.review("version")
        self.assertEqual(self.api.call_count, 2)
        method, path, payload = self.api.call_args.args
        self.assertEqual((method, path), ("PATCH", "/v1/appStoreReviewDetails/ours"))
        self.assertEqual(set(payload["data"]["attributes"]), {"demoAccountRequired", "notes"})

    def test_invalid_png_before_any_change(self):
        self.api.return_value = {"data": [{"id": "loc", "attributes": {"locale": "en-US"}}]}
        with TemporaryDirectory() as folder:
            Path(folder, "iphone-1.png").write_bytes(b"not a PNG")
            with self.assertRaises(OSError):
                store.shots("version", folder)
        self.assertEqual([call.args[0] for call in self.api.call_args_list], ["GET"])

    def test_failed_replacement_keeps_old_shot(self):
        self.api.side_effect = [{"data": [screenshot("old", "before")]}, OSError("offline")]
        with self.assertRaises(OSError):
            store.replace_shots("set", {"new": ("new.png", b"image")})
        self.assertEqual([call.args[0] for call in self.api.call_args_list], ["GET", "POST"])

    def test_unverified_shot_keeps_previous_set(self):
        old = screenshot("old", "before")
        self.api.side_effect = [{"data": [old]}, {"data": {"id": "new", "attributes": {"uploadOperations": []}}},
                                {}, *[{"data": [old, screenshot("new", "wrong")]}] * 60]
        with patch.object(store.time, "sleep"), self.assertRaises(SystemExit):
            store.replace_shots("set", {"new": ("new.png", b"image")})
        self.assertNotIn("DELETE", [call.args[0] for call in self.api.call_args_list])

    def test_ready_shot_is_reused_before_deletion(self):
        old, new = screenshot("old", "before"), screenshot("new", "after")
        self.api.side_effect = [{"data": [old, new]}, {"data": [old, new]}, {}, {}, {"data": [new]}]
        store.replace_shots("set", {"after": ("new.png", b"image")})
        self.assertEqual([call.args[0] for call in self.api.call_args_list], ["GET", "GET", "DELETE", "PATCH", "GET"])
        self.assertEqual(self.api.call_args_list[2].args[1], "/v1/appScreenshots/old")


if __name__ == "__main__":
    unittest.main()
