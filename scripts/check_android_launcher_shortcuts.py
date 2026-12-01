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
FOREGROUND = "@color/shortcut_icon_foreground"


def contrast_ratio(foreground, background):
    def luminance(color):
        channels = [int(color[index:index + 2], 16) / 255 for index in (1, 3, 5)]
        linear = [value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
                  for value in channels]
        return sum(value * weight for value, weight in zip(linear, (0.2126, 0.7152, 0.0722)))

    values = sorted((luminance(foreground), luminance(background)))
    return (values[1] + 0.05) / (values[0] + 0.05)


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
            self.assertEqual(vector.attrib, {
                ANDROID + "width": "24dp",
                ANDROID + "height": "24dp",
                ANDROID + "viewportWidth": "24",
                ANDROID + "viewportHeight": "24",
            }, "Keep the native glyph canvas transparent and untinted")
            self.assertEqual([child.tag for child in vector], ["path"],
                             "Only the glyph outline belongs in a shortcut; no background tile")
            path = vector.find("path")
            self.assertEqual(set(path.attrib), {ANDROID + "pathData", ANDROID + "fillColor"})
            self.assertTrue(path.get(ANDROID + "pathData", "").strip())
            self.assertEqual(path.get(ANDROID + "fillColor"), FOREGROUND,
                             "Glyph colors must resolve through the day/night resource")
        self.assertEqual(len(icons), 4)

    def test_shortcut_foreground_resolves_with_day_and_night_contrast(self):
        for qualifier, surface in (("values", "#FFFFFF"), ("values-night", "#222224")):
            with self.subTest(qualifier=qualifier):
                definitions = [
                    item.text.strip() if item.text else ""
                    for path in (RES / qualifier).glob("*.xml")
                    for item in ET.parse(path).getroot().findall("color")
                    if item.get("name") == FOREGROUND.removeprefix("@color/")
                ]
                self.assertEqual(len(definitions), 1,
                                 "Each theme must define its own shortcut foreground")
                color = definitions[0]
                self.assertRegex(color, r"^#(?:FF)?[0-9a-fA-F]{6}$",
                                 "Use an opaque color so menu contrast is predictable")
                rgb = "#" + color[-6:]
                self.assertGreaterEqual(contrast_ratio(rgb, surface), 4.5,
                                        "Shortcut glyph must remain legible on the MIUI menu surface")

    def test_public_deep_links_have_isolated_native_delivery(self):
        links = [f for f in self.activity.findall("intent-filter")
                 if any(d.get(ANDROID + "scheme") == "bakamusic" for d in f.findall("data"))]
        self.assertEqual(len(links), 1)
        link = links[0]
        self.assertEqual([a.get(ANDROID + "name") for a in link.findall("action")],
                         ["android.intent.action.VIEW"])
        self.assertEqual({c.get(ANDROID + "name") for c in link.findall("category")},
                         {"android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"})
        self.assertEqual([d.attrib for d in link.findall("data")], [{ANDROID + "scheme": "bakamusic"}])
        native = self.activity.find("meta-data[@" + ANDROID + "name='flutter_deeplinking_enabled']")
        self.assertIsNotNone(native)
        self.assertEqual(native.get(ANDROID + "value"), "false")
        audio = [f for f in self.activity.findall("intent-filter")
                 if any(d.get(ANDROID + "scheme") == "content" for d in f.findall("data"))]
        self.assertEqual(len(audio), 1, "Original audio opening stays independent")
        self.assertNotIn("android.intent.category.BROWSABLE",
                         {c.get(ANDROID + "name") for c in audio[0].findall("category")})


if __name__ == "__main__":
    unittest.main(verbosity=2)
