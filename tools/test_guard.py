#!/usr/bin/env python3
"""Tests use made-up values, joined at run time so this file passes its own scan."""
import os, subprocess, sys, tempfile, time, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import guard

# This file must pass its own scan, so test rows are put together when the tests run.
CHK, FAKE_DAY = "Check" + "ing", "2001-01" + "-0"
GUARD = str(Path(__file__).with_name("guard.py"))
BAD = {
    "Social Security number": "123-45" + "-6789",
    "card number": "4000 0566 " + "5566 5556",
    "email address": "pat@" + "bank.test",
    "phone number": "(212) 555" + "-0142",
    "account or routing number": "Account number: " + "000123456789",
    "home folder path": "/Users/" + "pat/file",
    "Plaid token": "access-" + "production-12345678-aaaa",
    "hard-coded secret": 'plaidSecret = "' + 'abcdef1234567890"',
    "private key": "-----BEGIN " + "PRIVATE KEY-----",
}


class Lines(unittest.TestCase):
    def test_bad(self):
        for why, s in BAD.items():
            self.assertIn(why, guard.scan_line(s))

    def test_ok(self):
        for s in ["let cents = " + "1234567", "id: 7f9c2ba4-e88f-11ee-9a8b-0242ac120002", "a@example.com",
                  "2026-12" + "-31", "let token = keychain.read(.plaid)", "4242424242424242"]:
            self.assertEqual(guard.scan_line(s), [], s)

    def test_near_misses(self):
        card = BAD["card number"]
        for s in [card + " 123", "12" + "/27 " + card, "let plaidSecret: String = " + '"abcdef' + '123456789"',
                  "PLAID_SECRET = " + "abcdef" * 3, "<string>" + "ab12" * 6 + "</string>", "Visa ending in" + " 4821",
                  "+1" + "2125550142"]:
            self.assertTrue(guard.scan_line(s), s)
        self.assertEqual(guard.scan_line("for i in 0...4821 {"), [])

    def rows(self, path, lines):
        return guard.scan_text(path, "\n".join(lines))

    def test_bank_rows(self):
        shop, day, amt, n = "Store", "2026-01" + "-0", ".2" + "5", range(1, 4)
        bad = {
            "whole dollars": [f"{day}{i} Store{i} {i}0" for i in n],
            "no dates": [f'{{"payee":"{shop}{i}","amount":{i}{amt}}}' for i in n],
            "one line": [" ".join(f'{{"payee":"{shop}{i}","amount":{i}0}}' for i in n)],
            "one row": [f"{day}1, Store, 1{amt}"],
            "balances": [f"{CHK} 1200", f"Savings: ${5},{0:03}", "| Visa | " + "340 |"],
            "comment": [f"// {w} {i}200" for i, w in enumerate((CHK, "Savings", "Visa"), 1)],
            "cents": [f'tx("Store{i}", {i}432)' for i in n],
            "fake date, cents": [f'tx("{FAKE_DAY}{i}", "Store{i}", {i}432)' for i in n],
            "bank suffix": [f"01/0{i} Store {i}{amt}CR" for i in n],
            "one row, suffix": [f"{day}1 Store USD1{amt}"],
            "split lines": [f'"date": "{day}{i}",\n"amount": {i}{amt}' for i in n],
            "code": [f'tx("Store{i}", "{i}{amt}")' for i in n],
            "fake name, real date": [f'tx("{day}{i}", "Fake Shop", "{i}{amt}")' for i in n],
            "fake date, real name": [f'tx("{FAKE_DAY}{i}", "Store{i}", "{i}{amt}")' for i in n],
        }
        made_up = [f"{FAKE_DAY}{i},Store {'abc'[i - 1]},{i}{amt}" for i in n]
        for rows in (['let s = """'] + made_up + ['"""'], [r + ",x" for r in made_up],
                     [f'"{FAKE_DAY}{i}",Store,"1,{i}00"' for i in n], ['let s = "' + "\\n".join(made_up) + '"']):
            self.assertTrue(self.rows("Tests/ATests.swift", rows), rows)
        for end in (amt, "45"):
            self.assertTrue(self.rows("a.swift", ["let x = 1 /*"] + [f"Store {i}{end}" for i in n] + ["*/"]))
        for row in ('"Store%d": 54' + "32,", 'tx("Store%d", amountCents: 54' + "32)"):
            self.assertTrue(self.rows("a.swift", [row % i for i in n]), row)
        for d in ("12-0%d-2026", "12/0%d", "Dec %d, " + "2026", "%d Dec " + "2026", "2026/12" + "/0%d"):
            bad[d] = [f"{d % i} Shop {i}0" for i in n]
        for path in ("docs/notes.md", "Tests/LedgerTests.swift", "Sources/App.swift"):
            for why, lines in bad.items():
                if why != "balances" or path.endswith(".md"):  # bare text isn't Swift; comments and strings are tested below
                    self.assertTrue(self.rows(path, lines), (path, why))
        for row in (f"| %d | {CHK} | 5234 |", f"| **{CHK}** | **$%d234** |", f"| `{CHK}` | %d234 |", f"- {CHK} -> $%d234", f"- **{CHK}**: $%d234", f"%d. {CHK}: $1234", f"- {CHK} \u2014 $%d234", f"| {CHK} | $%d,234 | cash |", f"{CHK} = %d234"):
            for path, mark in (("a.md", ""), ("a.swift", "// ")):
                self.assertTrue(self.rows(path, [mark + row % i for i in n]), (path, row))
            self.assertTrue(self.rows("a.swift", ['let s = """'] + [row % i for i in n] + ['"""']), row)
        self.assertTrue(self.rows("a.yml", [f"- payee: Store{i}\n  amount: {i}432" for i in n]))
        self.assertTrue(guard.scan_text("a.swift", '"mask": ' + '"0000"'))
        self.assertTrue(self.rows("x.plist", [f"<string>Shop</string>\n<real>{i}{amt}</real>" for i in n]))

    def test_fake_format_is_allowed_in_tests(self):
        amt, n = ".2" + "5", range(1, 9)
        for path in ("Tests/LedgerTests.swift", "Sources/FakeData/Generator.swift"):
            self.assertEqual(self.rows(path, [f'tx("{FAKE_DAY}{i}", "Fake Shop {i}", "{i}{amt}")' for i in n]), [])
            self.assertEqual(self.rows(path, [f'date: "{FAKE_DAY}{i}",\npayee: "Fake Shop",\namount: "{i}{amt}"' for i in n]), [])
        self.assertTrue(self.rows("Sources/App.swift", [f'tx("{FAKE_DAY}{i}", "Fake Shop", "{i}{amt}")' for i in n]))
        card = BAD["card number"]
        self.assertTrue(self.rows("Tests/ATests.swift", [f'"Fake {card}"']))

    def test_ordinary_code_is_allowed(self):
        layout = [".frame(", *(f"{w}: 600," for w in ("minWidth", "idealWidth", "minHeight")), ")"] + ["Spacer(minLength: " + "20)"] * 3
        layout += [*(f"{w}: {i}00," for i, w in enumerate(("small", "medium", "large"), 1))] + ['Text("Goal").frame(width: 100)'] * 3
        checks = [f"XCTAssertEqual({CHK.lower()}.balance, 12" + "00)"] * 3 + [f'#expect(balance("{CHK}") == 1200, "after payment")'] * 3
        fakes = [f'date: "{FAKE_DAY}3",', 'payee: "Fake Shop",', "cents: -" + "5400"] * 4 + [f'tx("{FAKE_DAY}3", "Fake Shop", 5432)'] * 4
        layout += ["// The default width is 600", "// Needs macOS 26", 'let glob = "Sources/*"'] * 3
        dated = [f'#expect(net(on: "{FAKE_DAY}1", "all") == 1200)', f'close("{FAKE_DAY}1", 1200)', f'range(from: "{FAKE_DAY}1", to: "{FAKE_DAY}9", every: 7)'] * 3
        for path in ("Tests/ATests.swift", "Sources/View.swift"):
            self.assertEqual(self.rows(path, layout + checks), [], path)
        self.assertEqual(self.rows("Tests/ATests.swift", fakes + dated), [])
        self.assertEqual(self.rows("Sources/View.swift", [
            'Text("Budget").padding(12).opacity(0.25)', 'Text("Goal").frame(width: 100)', 'Text("Net").opacity(0.75)',
            "case 10:", "return 100", "let x = 1200", "// 2026-01" + "-01", f"Line({CHK.lower()}, cents: -12" + "000)", 'title: "Net worth", value: 3']), [])

    def test_long_rule_lines_are_quick(self):
        start = time.monotonic()
        self.rows("a.md", ["x" + c * 5000 + "!" for c in "-*. |"])
        self.assertLess(time.monotonic() - start, 2)

    def test_claude_links_are_refused_in_messages(self):
        for s in ("https://claude.ai/code/session_x", "Claude-Session: x"):
            self.assertTrue(guard.scan_message("Add x\n\n" + s), s)
        self.assertEqual(guard.scan_message("Add x\n\nCo-Authored-By: Claude <noreply@anthropic.com>"), [])

    def test_only_known_file_types(self):
        ok = lambda n: not guard.scan_files([n], lambda _: b"hello")
        for n in ["notes.txt", "notes.json", "notes", "a.html", "Tests/data.json", "x.rtf"]:
            self.assertFalse(ok(n), n)
        for n in ["Sources/A.swift", "Package.resolved", "App/Assets.xcassets/Contents.json", "Themes/default.json", ".githooks/pre-push"]:
            self.assertTrue(ok(n), n)

    def test_file_names(self):
        for n in ["a.csv.txt", "a.csv~", "prod.env", ".env", "Assets.xcassets/x.pdf"]:
            self.assertTrue(guard.BAD_FILES.search(n), n)
        self.assertFalse(guard.BAD_FILES.search("Sources/Database.swift"))

    def test_hook(self):
        for c in ["git commit -nm x", "git commit -anm x", "git commit --no-verif", "git push --no-verify",
                  "git -c core.hookspath=/tmp commit",
                  "git commit -m \"$(cat <<'EOF'\na; b\nEOF\n)\" --no-verify", "git commit -m 'a; b' -n",
                  "git push \\\n  --no-verify", "git commit -F - <<'EOF' -n\nx\nEOF"]:
            self.assertEqual(guard.hook(c), 2, c)
        for c in ["git commit -m x", "git commit -am 'new thing'", "git log -n 3", "git commit -m 'use -n here'", "git config core.hooksPath .githooks"]:
            self.assertEqual(guard.hook(c), 0, c)


class Repo(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.git("init", "-q")
        for k, v in [("user.name", "t"), ("user.email", "t@example.com")]:
            self.git("config", k, v)
        self.git("commit", "-q", "--allow-empty", "-m", "start")

    def tearDown(self):
        self.t.cleanup()

    def git(self, *a):
        return subprocess.run(["git", *a], cwd=self.t.name, check=True, capture_output=True, text=True).stdout.strip()

    def guard(self, *a):
        env = {**os.environ, "CLAUDECODE": "1"}
        return subprocess.run([sys.executable, GUARD, *a], cwd=self.t.name, capture_output=True, text=True, env=env)

    def stage(self, name, text):
        Path(self.t.name, name).write_text(text)
        self.git("add", "-f", name)

    def test_value_is_never_printed(self):
        secret = BAD["card number"]
        self.stage("a.swift", "x\n" + secret)
        for cmd in ("scan", "show", "pre-commit"):
            r = self.guard(cmd)
            self.assertEqual(r.returncode, 1)
            self.assertIn("a.swift:2", r.stderr)
            self.assertNotIn(secret, r.stdout + r.stderr)

    def test_data_files_blocked(self):
        self.stage("statement.CSV", "a,b")
        self.assertEqual(self.guard("scan").returncode, 1)

    def test_review_covers_only_the_exact_tree(self):
        self.stage("a.swift", "one")
        self.assertEqual(self.guard("pre-commit").returncode, 1)
        self.assertEqual(self.guard("approve", "commit", self.git("write-tree")).returncode, 0)
        self.assertEqual(self.guard("pre-commit").returncode, 0)
        old = self.git("write-tree")
        self.stage("a.swift", "two")
        self.assertEqual(self.guard("pre-commit").returncode, 1)
        self.assertEqual(self.guard("approve", "commit", old).returncode, 1)

    def test_removed_data_is_never_shown(self):
        secret = BAD["card number"]
        self.stage("a.swift", secret)
        self.stage("s.csv", secret)
        self.git("commit", "-qm", "a")
        self.stage("a.swift", "clean")
        self.git("rm", "-qf", "s.csv")
        r = self.guard("show")
        self.assertEqual(r.returncode, 0)
        self.assertIn("clean", r.stdout)
        self.assertNotIn(secret, r.stdout + r.stderr)

    def test_attributes_cannot_hide_text(self):
        self.stage(".gitattributes", "*.md -diff")
        self.stage("a.md", "look at me")
        self.assertIn("look at me", self.guard("show").stdout)

    def test_push_needs_review_of_every_commit(self):
        self.stage("a.swift", "one")
        self.git("commit", "-qm", "a")
        c = self.git("rev-parse", "HEAD")
        push = lambda: subprocess.run([sys.executable, GUARD, "pre-push"], cwd=self.t.name, text=True, capture_output=True,
                                      input=f"refs/heads/m {c} refs/heads/m {'0' * 40}\n", env={**os.environ, "CLAUDECODE": "1"})
        self.assertEqual(push().returncode, 1)
        for tree in self.git("log", "--format=%T").split():
            self.assertEqual(self.guard("approve", "commit", tree).returncode, 0)
        self.assertEqual(push().returncode, 0)

    def test_untracked_and_ignored_files_block_a_build(self):
        self.stage(".gitignore", "*.gen.swift\n")
        self.git("commit", "-qm", "a")
        Path(self.t.name, "x.gen.swift").write_text("hidden")
        self.git("config", "status.showUntrackedFiles", "no")
        self.assertIn("local files", self.guard("build-check").stderr)

    def test_ignored_code_in_app_folders_blocks_a_build(self):
        """Xcode compiles these files, but no reviewer would ever see them."""
        self.stage(".gitignore", ".build/\nDerivedData/\nxcuserdata/\n__pycache__/\n")
        self.git("commit", "-qm", "x", "--allow-empty")
        def put(name):
            f = Path(self.t.name, name)
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text("let x = 1")
            return f
        for name in (".build/a.swift", "DerivedData/a.swift", "Budgie.xcodeproj/xcuserdata/a",
                     "Budgie.xcodeproj/project.xcworkspace/xcuserdata/a", "tools/__pycache__/a.pyc"):
            put(name)
        self.assertNotIn("local files", self.guard("build-check").stderr)
        for folder in ("Shared", "Budgie", "Shared/Deep"):
            for name in (".build", "DerivedData", "xcuserdata", "__pycache__"):
                f = put(f"{folder}/{name}/a.swift")
                self.assertIn("local files", self.guard("build-check").stderr, f)
                f.unlink()
                self.assertNotIn("local files", self.guard("build-check").stderr, f)

    def test_unpinned_packages_block_a_build(self):
        self.stage("Package.swift", '.package(url: "https://example.com/a", from: "1.0.0")')
        self.git("commit", "-qm", "a")
        self.assertIn("Package.resolved", self.guard("build-check").stderr)

    def test_packages_must_be_inspectable(self):
        src = Path(self.t.name, ".build/release/SourcePackages/checkouts/a")
        src.mkdir(parents=True)
        run = lambda *a: subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *a], cwd=src, check=True,
                                        capture_output=True, text=True).stdout.strip()
        self.stage(".gitignore", ".build/\n")
        self.stage("Package.swift", '.package(url: "https://example.com/a.git", exact: "1.0.0")')
        pin = lambda rev: self.stage("Package.resolved", '{"pins":[{"location":"https://example.com/a.git","state":{"revision":"%s"}}]}' % rev)
        pin("0" * 40)
        self.git("commit", "-qm", "a")
        head = lambda: self.git("rev-parse", "HEAD")
        self.assertEqual(self.guard("approve", "build", head()).returncode, 1)
        run("init", "-q")
        run("commit", "-q", "--allow-empty", "-m", "x")
        self.assertIn("can't inspect", self.guard("packages").stderr)
        pin(run("rev-parse", "HEAD"))
        self.git("commit", "-qm", "b")
        self.assertEqual(self.guard("approve", "build", head()).returncode, 0)
        self.assertEqual(self.guard("build-check").returncode, 0)
        index = Path(src, ".git/index")
        index.write_text("broken")
        self.assertEqual(self.guard("build-check").returncode, 1)
        index.unlink()
        self.assertEqual(self.guard("build-check").returncode, 0)
        Path(src, "changed.swift").write_text("x")
        self.assertEqual(self.guard("build-check").returncode, 1)

    def test_code_outside_the_repo_is_refused(self):
        for d in ("Packages/App", "Budgie.xcodeproj"):
            Path(self.t.name, d).mkdir(parents=True)
        for name, text, bad in [("Package.swift", '.package(path: "../other")', True),
                                ("Package.swift", '.package(path: "V/../../o")', True),
                                ("Package.swift", "", False),
                                ("Packages/App/Package.swift", '.package(path: "../Core")', False),
                                ("Budgie.xcodeproj/project.pbxproj", "path = ../Other/Secret.swift;", True),
                                ("Budgie.xcodeproj/project.pbxproj", "path = Sources/A.swift;", False)]:
            self.stage(name, text)
            self.git("commit", "-qm", "a")
            check = self.assertIn if bad else self.assertNotIn
            check("outside this repo", self.guard("build-check").stderr, text)

    def test_unreadable_target_path_is_refused(self):
        self.stage("Package.swift", '.target(name: "X", path: p)')
        self.git("commit", "-qm", "a")
        self.assertIn("can't read", self.guard("build-check").stderr)

    def test_every_declared_package_is_pinned(self):
        self.stage("Package.resolved", '{"pins":[]}')
        for text in ('.package(url: "https://example.com/a", from: "1.0.0")', '.package(id: "a.b", from: "1.0.0")',
                     ".package(url: address, exact: v)", '.binaryTarget(name: "x", url: "y")'):
            self.stage("Package.swift", text)
            self.assertEqual(self.guard("packages").returncode, 1, text)

    def test_build_needs_clean_reviewed_commit(self):
        self.stage("a.swift", "one")
        self.assertIn("local files", self.guard("build-check").stderr)
        self.git("commit", "-qm", "a")
        self.assertEqual(self.guard("build-check").returncode, 1)
        self.assertEqual(self.guard("approve", "build", self.git("rev-parse", "HEAD")).returncode, 0)
        self.assertEqual(self.guard("build-check").returncode, 0)


if __name__ == "__main__":
    unittest.main()
