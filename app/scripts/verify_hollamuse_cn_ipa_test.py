#!/usr/bin/env python3
"""Tests for the iPhone-only Hollamuse IPA target layout."""

from __future__ import annotations

import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).with_name("verify_hollamuse_cn_ipa.py")
SPEC = importlib.util.spec_from_file_location("verify_hollamuse_cn_ipa", SCRIPT)
assert SPEC and SPEC.loader
ipa_verifier = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = ipa_verifier
SPEC.loader.exec_module(ipa_verifier)


class HollamuseIpaTargetTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        self.payload = Path(self.temp_dir.name) / "Payload"
        self.app = self.payload / "Hollamuse.app"
        self.widget = self.app / "PlugIns" / "HollamuseWidget.appex"
        self.widget.mkdir(parents=True)

    def test_accepts_app_and_widget_without_watch_app(self) -> None:
        targets = ipa_verifier.app_targets(self.payload, "com.example.hollamuse")

        self.assertEqual(targets["com.example.hollamuse"], self.app)
        self.assertEqual(targets["com.example.hollamuse.widget"], self.widget)

    def test_rejects_an_unexpected_watch_app(self) -> None:
        watch_app = self.app / "Watch" / "HollamuseWatch.app"
        watch_app.mkdir(parents=True)

        with self.assertRaisesRegex(ValueError, "Unexpected Watch app"):
            ipa_verifier.app_targets(self.payload, "com.example.hollamuse")

    def test_rejects_nested_firebase_config(self) -> None:
        config = self.app / "Config" / "Prod"
        config.mkdir(parents=True)
        (config / "GoogleService-Info.plist").touch()
        with self.assertRaisesRegex(ValueError, "GoogleService-Info"):
            ipa_verifier.app_targets(self.payload, "com.example.hollamuse")

    def test_requires_the_widget_extension(self) -> None:
        self.widget.rmdir()
        self.widget.parent.rmdir()

        with self.assertRaisesRegex(ValueError, "Expected one Hollamuse widget"):
            ipa_verifier.app_targets(self.payload, "com.example.hollamuse")


if __name__ == "__main__":
    unittest.main()
