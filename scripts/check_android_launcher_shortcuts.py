#!/usr/bin/env python3
"""Validate launcher declarations without building or installing an APK."""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / "android/app/src/main"
RES = MAIN / "res"
ANDROID = "{http://schemas.android.com/apk/res/android}"
TARGETS = {"search", "favorites", "history", "settings"}
ACTION = "cc.baka.music.action.SHORTCUT"


class LauncherShortcutContract(unittest.TestCase):
    def setUp(self):
        self.manifest = ET.parse(MAIN / "AndroidManifest.xml").getroot()
        self.activity = self.manifest.find("./application/activity[@" + ANDROID + "name='.MainActivity']")
        self.assertIsNotNone(self.activity)
        metadata = self.activity.find("meta-data[@" + ANDROID + "name='android.app.shortcuts']")
        self.assertIsNotNone(metadata)
        reference = metadata.get(ANDROID + "resource")
        self.assertTrue(reference.startswith("@xml/"))
        self.shortcuts = ET.parse(RES / "xml" / (reference[5:] + ".xml")).getroot()

    def test_four_explicit_non_playback_destinations(self):
        shortcuts = self.shortcuts.findall("shortcut")
        self.assertEqual(len(shortcuts), 4)
        self.assertEqual({item.get(ANDROID + "shortcutId") for item in shortcuts}, TARGETS)
        for shortcut in shortcuts:
            with self.subTest(target=shortcut.get(ANDROID + "shortcutId")):
                self.assertEqual(shortcut.get(ANDROID + "enabled"), "true")
                intents = shortcut.findall("intent")
                self.assertEqual(len(intents), 1)
                intent = intents[0]
                self.assertEqual(intent.get(ANDROID + "action"), ACTION)
                self.assertEqual(intent.get(ANDROID + "targetPackage"), "cc.baka.music")
                self.assertEqual(intent.get(ANDROID + "targetClass"), "cc.baka.music.MainActivity")
                self.assertEqual(intent.get(ANDROID + "data"),
                                 "bakamusic://" + shortcut.get(ANDROID + "shortcutId"))
                self.assertEqual(len(intent), 0, "Shortcut must not inject playback parameters")

    def test_localized_labels_and_dedicated_consistent_vectors(self):
        labels = {}
        for qualifier in ("values", "values-zh"):
            labels[qualifier] = {
                item.get("name"): item.text
                for path in (RES / qualifier).glob("*.xml")
                for item in ET.parse(path).getroot().findall("string")
            }
        icons = set()
        for shortcut in self.shortcuts.findall("shortcut"):
            for attribute in ("shortcutShortLabel", "shortcutLongLabel"):
                reference = shortcut.get(ANDROID + attribute)
                self.assertTrue(reference.startswith("@string/"))
                for qualifier, strings in labels.items():
                    self.assertTrue(strings.get(reference[8:], "").strip(), qualifier + ": " + reference)
            icon = shortcut.get(ANDROID + "icon")
            self.assertTrue(icon.startswith("@drawable/"))
            icons.add(icon)
            vector = ET.parse(RES / "drawable" / (icon[10:] + ".xml")).getroot()
            self.assertEqual(vector.tag, "vector")
            self.assertEqual(vector.get(ANDROID + "width"), "48dp")
            self.assertEqual(vector.get(ANDROID + "height"), "48dp")
            self.assertEqual(vector.get(ANDROID + "viewportWidth"), "48")
            self.assertEqual(vector.get(ANDROID + "viewportHeight"), "48")
            self.assertGreater(len(vector.findall(".//path")), 1)
        self.assertEqual(len(icons), 4)

    def test_shortcuts_do_not_enable_external_uri_routing(self):
        for intent_filter in self.activity.findall("intent-filter"):
            self.assertFalse(any(data.get(ANDROID + "scheme") == "bakamusic"
                                 for data in intent_filter.findall("data")))
            self.assertFalse(any(category.get(ANDROID + "name") == "android.intent.category.BROWSABLE"
                                 for category in intent_filter.findall("category")))
        self.assertTrue(any(data.get(ANDROID + "scheme") == "content"
                            for data in self.activity.findall("intent-filter/data")),
                        "Existing original-audio opening must remain available")


if __name__ == "__main__":
    unittest.main(verbosity=2)
