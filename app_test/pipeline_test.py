"""Source-only checks: python -m unittest discover -s app_test -p '*_test.py'."""
import importlib.util
import csv
from datetime import datetime, time, timedelta, timezone
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

try:
    import numpy as np
    from PIL import Image, ImageDraw
except ImportError:
    np = Image = ImageDraw = None

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("prep_art", ROOT / "prep_art.py")
art = None
if Image is not None:
    art = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(art)


class PipelineTest(unittest.TestCase):
    def test_pacing_and_shared_trouble_vectors(self):
        spec = importlib.util.spec_from_file_location("pacing_check", ROOT / "app_test/pacing_check.py")
        pacing = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(pacing)
        result = pacing.simulate()
        self.assertLessEqual(result["farming_day"], 2)
        self.assertLessEqual(result["max_working_day_gap"], 2)
        self.assertLessEqual(result["max_waiting_rounds"], 3)
        self.assertTrue(6 <= result["weeks"] <= 14, result)
        dart = (ROOT / "app_src/civ.dart").read_text(encoding="utf-8")
        kotlin = (ROOT / "android_src/Mood.kt").read_text(encoding="utf-8")
        self.assertIn("idleMinutes = 270", dart)
        self.assertIn("IDLE_MINUTES = 270", kotlin)
        with (ROOT / "app_test/trouble_vectors.csv").open() as rows:
            for row in csv.DictReader(rows):
                v = {key: int(value) for key, value in row.items()}
                now = datetime.fromtimestamp(v["now"] / 1000, timezone.utc)
                day = now.date() - timedelta(days=now.hour < 4)
                dawn = int(datetime.combine(day, time(4), timezone.utc).timestamp() * 1000)
                noon = int(datetime.combine(day, time(12), timezone.utc).timestamp() * 1000)
                baseline = v["last"] if v["last"] >= dawn and v["last"] > 0 else max(v["start"], noon)
                self.assertEqual(baseline, v["idleFrom"], row)
                due = (v["work"] == 1 and v["start"] <= v["now"] < v["end"] and v["now"] >= v["rest"]
                       and not (v["focus"] > 0 and v["now"] < v["focus"] + 120 * 60000)
                       and v["now"] - baseline >= 270 * 60000)
                self.assertEqual(due, v["due"] == 1, row)
                self.assertEqual(v["day"] % 4, v["kind"], row)

    @unittest.skipIf(art is None, "Art checks need Pillow and NumPy")
    def test_moods_are_webp_and_missing_art_is_fine(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous = art.ROOT
            self.addCleanup(setattr, art, "ROOT", previous)
            art.ROOT = Path(tmp)
            art.main()
            self.assertFalse((art.ROOT / "app_src").exists())
            source = art.ROOT / "art" / "moods"
            source.mkdir(parents=True)
            for name in ("party", "calm", "bored", "judging", "fire", "asleep"):
                Image.new("RGB", (600, 800), (50, 80, 120)).save(source / f"{name}.png")
            (source / "_reference.png").write_bytes(b"ignored reference")
            art.main()
            outputs = list((art.ROOT / "app_src" / "res" / "drawable-nodpi").glob("*.webp"))
            self.assertEqual(len(outputs), 6)
            for out in outputs:
                with Image.open(out) as image:
                    self.assertEqual(image.size, (480, 480))
                    self.assertEqual(image.format, "WEBP")

    @unittest.skipIf(art is None, "Art checks need Pillow and NumPy")
    def test_voxel_sheets_and_reference_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous = art.ROOT
            self.addCleanup(setattr, art, "ROOT", previous)
            art.ROOT = Path(tmp)
            source = art.ROOT / "art" / "voxel"
            source.mkdir(parents=True)
            sheet = Image.new("RGBA", (192, 192))
            draw = ImageDraw.Draw(sheet)
            colors = [(220, 40, 40, 255), (40, 220, 40, 255), (40, 40, 220, 255), (220, 180, 40, 255)]
            for q, color in enumerate(colors):
                x, y = (q % 2) * 96, (q // 2) * 96
                draw.rectangle((x + 20, y + 18, x + 76, y + 78), fill=color)
            for name in ("stone", "farm", "brick", "trade", "steam", "electric", "circular", "nature", "robots1", "robots2"):
                sheet.save(source / f"{name}.png")
            (source / "_stone.png").write_bytes(b"ignored reference")
            (source / "unrelated.png").write_bytes(b"ignored unknown sheet")
            art.main()
            outputs = list((art.ROOT / "assets").rglob("*.png"))
            self.assertEqual(len(outputs), 40)
            for folder, names, size in [
                ("world", [f"{age}_{q}" for age in ("stone", "farm", "brick", "trade", "steam", "electric", "circular") for q in range(4)], 420),
                ("nature", [str(q) for q in range(4)], 512),
                ("robots", ["starter", "sparky", "striker", "ledger", "sorter", "rider", "climber", "diver"], 512),
            ]:
                for i, name in enumerate(names):
                    with Image.open(art.ROOT / "assets" / folder / f"{name}.png") as image:
                        self.assertEqual(image.size, (size, size))
                        self.assertEqual(image.getbbox()[3], size)
                        pixels = np.array(image)
                        solid = pixels[pixels[..., 3] == 255]
                        self.assertTrue(len(solid))
                        self.assertEqual(tuple(solid[len(solid) // 2]), colors[i % 4])
                        self.assertLess(pixels[0, 0, 3], 127)

    @unittest.skipIf(art is None, "Art checks need Pillow and NumPy")
    def test_treasure_and_chest_sheets(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous = art.ROOT
            self.addCleanup(setattr, art, "ROOT", previous)
            art.ROOT = Path(tmp)
            source = art.ROOT / "art" / "treasure"
            source.mkdir(parents=True)
            sheet = Image.new("RGBA", (192, 192))
            draw = ImageDraw.Draw(sheet)
            colors = [(220, 40, 40, 255), (40, 220, 40, 255), (40, 40, 220, 255), (220, 180, 40, 255)]
            for q, color in enumerate(colors):
                x, y = q % 2 * 96, q // 2 * 96
                draw.rectangle((x + 20, y + 18, x + 76, y + 78), fill=color)
            for name in [*(f"t{i}" for i in range(1, 7)), "chests"]:
                sheet.save(source / f"{name}.png")
            (source / "_reference.png").write_bytes(b"ignored")
            (source / "other.png").write_bytes(b"ignored")
            art.main()
            outputs = list((art.ROOT / "assets" / "treasures").glob("*.png"))
            self.assertEqual(len(outputs), 28)
            for names, size in [
                ([f"t{i}_{q}" for i in range(1, 7) for q in range(4)], 256),
                (["chest", "chest_open", "gold", "gold_open"], 420),
            ]:
                for i, name in enumerate(names):
                    with Image.open(art.ROOT / "assets" / "treasures" / f"{name}.png") as image:
                        self.assertEqual(image.size, (size, size))
                        self.assertEqual(image.getbbox()[3], size)
                        pixels = np.array(image)
                        solid = pixels[pixels[..., 3] == 255]
                        self.assertEqual(tuple(solid[len(solid) // 2]), colors[i % 4])
                        self.assertLess(pixels[0, 0, 3], 127)

    @unittest.skipIf(art is None, "Art checks need Pillow and NumPy")
    def test_upgrade_tool_trouble_sheets_and_optional_moods(self):
        with tempfile.TemporaryDirectory() as tmp:
            previous = art.ROOT
            self.addCleanup(setattr, art, "ROOT", previous)
            art.ROOT = Path(tmp)
            source = art.ROOT / "art" / "upgrades"
            source.mkdir(parents=True)
            sheet = Image.new("RGBA", (192, 192))
            draw = ImageDraw.Draw(sheet)
            for q in range(4):
                x, y = q % 2 * 96, q // 2 * 96
                draw.rectangle((x + 20, y + 18, x + 76, y + 78), fill=(60 + q * 40, 120, 180, 255))
            for name in ("up1", "up2", "tools", "trouble"):
                sheet.save(source / f"{name}.png")
            for name in ("flood", "goats", "crane"):
                Image.new("RGB", (600, 800), (60, 80, 120)).save(source / f"{name}.png")
            (source / "_reference.png").write_bytes(b"ignored")
            art.main()
            outputs = list((art.ROOT / "assets" / "upgrades").glob("*.png"))
            self.assertEqual(len(outputs), 16)
            for out in outputs:
                with Image.open(out) as image:
                    self.assertEqual(image.size, (256, 256))
                    self.assertEqual(image.mode, "RGBA")
            for name in ("flood", "goats", "crane"):
                with Image.open(art.ROOT / "app_src/res/drawable-nodpi" / f"mood_{name}.webp") as image:
                    self.assertEqual(image.size, (480, 480))
            self.assertIn("assets/upgrades/", (ROOT / "locked/pubspec.yaml").read_text())

    def test_manifest_patch_repairs_existing_entries_and_is_idempotent(self):
        build = (ROOT / "build.sh").read_text()
        patch = re.search(r"^perl -0777 -i -pe '(.+)'", build, re.M)[1]
        android = "{http://schemas.android.com/apk/res/android}"
        perl = shutil.which("perl")
        self.assertIsNotNone(perl)
        for entry in [
            "",
            '<activity android:name=".QuickAddActivity" android:exported="true" android:icon="@mipmap/ic_quick_add"><intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter></activity>',
            '<activity\n android:exported="true"\n android:name="com.vkant.habit_tracker.QuickAddActivity"\n>\n<intent-filter><action android:name="android.intent.action.MAIN"/></intent-filter>\n</activity>',
            '<activity android:name=".QuickAddActivity" android:exported="false"/>',
        ]:
            text = '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".MainActivity" android:exported="true"/>' + entry + '<receiver android:name=".MicWidget" android:exported="false"/></application></manifest>'
            for _ in range(2):
                patched = subprocess.run([perl, "-0777", "-pe", patch], input=text, text=True, capture_output=True, check=True).stdout
                root = ET.fromstring(patched)
                activities = root.findall("application/activity")
                quick = [a for a in activities if a.get(android + "name").endswith("QuickAddActivity")]
                self.assertEqual(len(quick), 1)
                self.assertEqual(quick[0].get(android + "exported"), "false")
                self.assertEqual(quick[0].get(android + "theme"), "@android:style/Theme.Translucent.NoTitleBar")
                self.assertIsNone(quick[0].get(android + "icon"))
                self.assertEqual(list(quick[0]), [])
                self.assertEqual(sum(n.get(android + "exported") == "true" for n in root.iter()), 1)
                self.assertEqual(len(root.findall("application/receiver")), 1)
                if _ == 1:
                    self.assertEqual(text, patched)
                text = patched
        self.assertIn('= 1 ] ||', build)
        locked = (ROOT / "locked/pubspec.yaml").read_text()
        self.assertIn('assets/nature/', locked)
        self.assertIn('assets/treasures/', locked)
        self.assertFalse(list((ROOT / "app_src" / "res").rglob("ic_quick_add*")))

    def test_nudge_registration_upgrades_existing_projects_without_exports_or_permissions(self):
        build = (ROOT / "build.sh").read_text()
        patch = build.split("# Keep this separate", 1)[1].split("# Quiet mode", 1)[0]
        patch = patch[patch.index("\nif "):]
        android = "{http://schemas.android.com/apk/res/android}"
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.xml"
            text = '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".MainActivity" android:exported="true"/><receiver android:name=".WorldWidget" android:exported="false"/></application></manifest>'
            manifest.write_text(text)
            for _ in range(2):
                subprocess.run([shutil.which("bash"), "-c", "M=manifest.xml\n" + patch], cwd=tmp, check=True, capture_output=True)
                patched = manifest.read_text()
                root = ET.fromstring(patched)
                nudges = [n for n in root.findall("application/receiver") if n.get(android + "name") == ".NudgeWidget"]
                self.assertEqual(len(nudges), 1)
                self.assertEqual(nudges[0].get(android + "exported"), "false")
                self.assertEqual(nudges[0].get(android + "label"), "Nudge")
                self.assertEqual(nudges[0].find("meta-data").get(android + "resource"), "@xml/widget_nudge")
                self.assertEqual(sum(n.get(android + "exported") == "true" for n in root.iter()), 1)
                self.assertFalse(root.findall("uses-permission"))
                if _ == 1:
                    self.assertEqual(patched, text)
                text = patched
        provider = ET.parse(ROOT / "app_src/res/xml/widget_nudge.xml").getroot()
        self.assertEqual(provider.get(android + "updatePeriodMillis"), "1800000")
        self.assertEqual(provider.get(android + "targetCellWidth"), "2")
        self.assertEqual(provider.get(android + "targetCellHeight"), "2")

    def test_quiet_registration_upgrades_with_only_policy_access_and_a_private_boot_receiver(self):
        build = (ROOT / "build.sh").read_text()
        patch = build.split("# Quiet mode", 1)[1].split("\nG=", 1)[0]
        patch = patch[patch.index("\nif "):]
        android = "{http://schemas.android.com/apk/res/android}"
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.xml"
            manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".MainActivity" android:exported="true"/></application></manifest>')
            for _ in range(2):
                before = manifest.read_text()
                subprocess.run([shutil.which("bash"), "-c", "M=manifest.xml\n" + patch], cwd=tmp, check=True, capture_output=True)
                text = manifest.read_text()
                root = ET.fromstring(text)
                self.assertEqual([n.get(android + "name") for n in root.findall("uses-permission")],
                                 ["android.permission.ACCESS_NOTIFICATION_POLICY"])
                receiver, = root.findall("application/receiver")
                self.assertEqual(receiver.get(android + "name"), ".QuietReceiver")
                self.assertEqual(receiver.get(android + "exported"), "false")
                self.assertEqual(receiver.find("intent-filter/action").get(android + "name"), "android.intent.action.BOOT_COMPLETED")
                self.assertEqual(sum(n.get(android + "exported") == "true" for n in root.iter()), 1)
                if _:
                    self.assertEqual(text, before)


if __name__ == "__main__":
    unittest.main()
