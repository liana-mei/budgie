#!/usr/bin/env python3
"""Checks that Budgie and Budgie Dev stay apart and that Budgie can't build without its review. Runs anywhere."""
import os, plistlib, re, shutil, subprocess, tempfile, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = (ROOT / "Budgie.xcodeproj/project.pbxproj").read_text()


def config(name):
    lines = (ROOT / "Config" / f"{name}.xcconfig").read_text().splitlines()
    return dict(re.split(r"\s*=\s*", l, maxsplit=1) for l in lines if re.match(r"\w+\s*=", l))


def objects(kind):
    return re.findall(r"= \{\n\t\t\tisa = %s;\n.*?\n\t\t\};" % kind, PROJECT, re.S)


def names(body, key):
    return re.findall(r"/\* (.+?) \*/", re.search(rf"\b{key} = \((.*?)\);", body, re.S).group(1))


TARGETS = {re.search(r'\tname = "?([^";]+)', t).group(1): t for t in objects("PBXNativeTarget")}


class Separation(unittest.TestCase):
    def test_app_ids(self):
        ids = [config(n)["PRODUCT_BUNDLE_IDENTIFIER"] for n in ("Budgie", "BudgieDev", "BudgieTests")]
        self.assertEqual(ids[:2], ["io.github.liana-mei.budgie", "io.github.liana-mei.budgie.dev"])
        self.assertEqual(len(set(ids)), 3)
        code = (ROOT / "Shared/AppIdentity.swift").read_text()
        self.assertEqual(re.findall(r'case \w+ = "([^"]+)"', code), ids[:2])

    def test_each_app_names_itself(self):
        self.assertIn("Startup.storage(for: .budgie)", (ROOT / "Budgie/BudgieApp.swift").read_text())
        self.assertIn("Startup.storage(for: .budgieDev)", (ROOT / "BudgieDev/BudgieDevApp.swift").read_text())

    def test_permissions(self):
        """A new permission must be added here on purpose. Neither app may share storage with the other."""
        sandbox = {"com.apple.security.app-sandbox": True}
        # Only files the person picks in a macOS file window, for encrypted export and restore.
        picked = {"com.apple.security.files.user-selected.read-write": True}
        for n, expected in (("Budgie", sandbox), ("BudgieDev", sandbox | picked)):
            path = config(n)["CODE_SIGN_ENTITLEMENTS"]
            self.assertEqual(path, f"{n}/{n}.entitlements")
            self.assertEqual(plistlib.loads((ROOT / path).read_bytes()), expected)

    def test_test_builds_leave_the_app_out(self):
        """Xcode gives an app built for testing extra permissions, including reading the whole disk."""
        schemes = {p.stem: p.read_text() for p in ROOT.glob("Budgie.xcodeproj/xcshareddata/xcschemes/*.xcscheme")}
        self.assertEqual(set(schemes), {"Budgie", "Budgie Dev"})
        for text in schemes.values():
            self.assertEqual(re.findall(r'buildForTesting = "(\w+)"', text), ["NO"])

    def test_other_programs_cannot_attach_to_the_real_app(self):
        self.assertEqual(config("Budgie")["CODE_SIGN_INJECT_BASE_ENTITLEMENTS"], "NO")

    def test_fake_data_is_not_in_the_real_app(self):
        self.assertEqual(names(TARGETS["Budgie"], "fileSystemSynchronizedGroups"), ["Shared", "Budgie"])
        self.assertIn("FakeData", names(TARGETS["Budgie Dev"], "fileSystemSynchronizedGroups"))
        self.assertNotIn("Budgie", names(TARGETS["Budgie Dev"], "fileSystemSynchronizedGroups"))

    def test_core_is_plain_swift(self):
        """No interface or Apple-only code, so its tests also run on GitHub's Linux machines."""
        files = list(ROOT.glob("Core/**/*.swift"))
        self.assertTrue(files)
        for f in files:
            self.assertLessEqual(set(re.findall(r"(?m)^\s*(?:@\w+ )*(?:public |internal )?import (?:\w+ )?(\w+)", f.read_text())), {"Foundation"}, f.name)

    def test_settings_live_only_in_config_files(self):
        """Settings in the project file would override Config and slip past the checks above."""
        found = objects("XCBuildConfiguration")
        self.assertEqual(len(found), 12)
        for c in found:
            self.assertRegex(c, r"buildSettings = \{\s*\};")


    def test_shared_settings_cannot_override_the_apps(self):
        """Conditional settings, such as NAME[config=Release], would slip past the checks above."""
        for path in ROOT.glob("Config/*.xcconfig"):
            self.assertNotRegex(path.read_text(), r"(?m)^\s*\w+\[", path.name)
        for n in ("Base", "Debug", "Release"):
            self.assertFalse({"PRODUCT_BUNDLE_IDENTIFIER", "CODE_SIGN_ENTITLEMENTS"} & set(config(n)))


class OneTheme(unittest.TestCase):
    """Fonts and colors come from Screens/Theme.swift, so one file changes the whole look."""
    THEMED = r"theme\.\w+"
    OWN_STYLE = re.compile(
        # Types, and changes to a font or color.
        r"\b(?:NS|UI|CG)?(?:Font|Color)\b|\.(?:bold|italic|monospaced|monospacedDigit|weight|fontWeight|fontDesign|fontWidth|colorMultiply)\("
        # Named colors, wherever they are passed.
        r"|[(:,=?]\s*\.(?:red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|black|gray|primary|secondary|tertiary|quaternary)\b"
        # Styling calls that take anything but the theme. Both halves of a choice must come from it.
        r"|\.(?:font|foregroundStyle|foregroundColor|accentColor|tint|background|listRowBackground|fill|stroke|strokeBorder|border|shadow)\("
        rf"(?!{THEMED}(?:\([^()]*\))?\)|[^()?]* \? {THEMED} : {THEMED}\))")

    def test_screens_use_the_theme(self):
        theme = ROOT / "Screens/Theme.swift"
        files = [p for d in ("Screens", "Shared", "BudgieDev", "Budgie") for p in ROOT.glob(f"{d}/**/*.swift") if p != theme]
        self.assertGreater(len(files), 5)
        for f in files:
            for n, line in enumerate(f.read_text().splitlines(), 1):
                self.assertIsNone(self.OWN_STYLE.search(line.split("//")[0]), f"{f.name}:{n} sets its own font or color")

    def test_the_check_notices(self):
        for bad in (".font(.title)", ".font(Font.body)", ".foregroundStyle(.red)", "Color.blue", ".tint(.orange)", "NSColor.red",
                    ".foregroundStyle(x ? .red : .blue)", ".foregroundStyle(x ? theme.accent : .red)", ".font(x ? theme.body : .title)",
                    ".foregroundStyle(theme.text, .red)", ".font(theme.body.weight(.bold))", 'amount("a", .red)', ".overlay(.red)",
                    ".accentColor(.red)", ".listRowBackground(.red)", ".background(.bar)", ".bold()", ".monospacedDigit()"):
            self.assertRegex(bad, self.OWN_STYLE)
        for good in (".font(theme.body)", ".foregroundStyle(a == .b ? theme.accent : theme.quiet)", ".background(theme.banner)",
                     ".foregroundStyle(theme.balance(money < .zero))"):
            self.assertNotRegex(good, self.OWN_STYLE)


class ReviewGate(unittest.TestCase):
    def test_review_is_the_first_phase_of_budgie_only(self):
        self.assertEqual(names(TARGETS["Budgie"], "buildPhases")[0], "Require build review")
        for n in set(TARGETS) - {"Budgie"}:
            self.assertNotIn("Require build review", names(TARGETS[n], "buildPhases"))

    def test_review_always_runs(self):
        phases = objects("PBXShellScriptBuildPhase")
        self.assertEqual(len(phases), 1)
        self.assertIn("alwaysOutOfDate = 1;", phases[0])
        self.assertIn("runOnlyForDeploymentPostprocessing = 0;", phases[0])
        self.assertIn(r'"exec /bin/sh \"$SRCROOT/tools/xcode-build-review.sh\"\n"', phases[0])

    def test_script_stops_the_build_unless_the_check_passes(self):
        for code in (0, 1):
            with tempfile.TemporaryDirectory() as d:
                (Path(d) / "tools").mkdir()
                shutil.copy(ROOT / "tools/xcode-build-review.sh", Path(d) / "tools")
                (Path(d) / "tools/guard.py").write_text(f"import sys\nsys.exit({code} if sys.argv[1:] == ['build-check'] else 9)\n")
                r = subprocess.run(["/bin/sh", f"{d}/tools/xcode-build-review.sh"], env={**os.environ, "SRCROOT": d},
                                   capture_output=True, text=True)
                self.assertEqual(r.returncode, code)
                self.assertEqual("error: " in r.stdout, code != 0)


if __name__ == "__main__":
    unittest.main()
