#!/usr/bin/env python3
"""Budgie safety gate. Standard library only. Findings never print the matched value.

  guard.py scan             scan staged changes
  guard.py scan --all       scan every tracked file (used by CI)
  guard.py message FILE     scan a commit message
  guard.py scan-commits A..B  scan each commit's files, message and author
  guard.py show [COMMIT]    print the staged change or a commit, only if the scan is clean
  guard.py pre-commit       scan, then require a commit review of this exact staged tree
  guard.py pre-push         the same checks for every commit not yet on GitHub
  guard.py hook             Claude Code check that refuses skipping these hooks
  guard.py inventory        list network, logging, export and dependency code
  guard.py packages         list each package's source folder, or fail if one can't be inspected
  guard.py build-check      require a build review of this exact commit
  guard.py approve commit|build HASH   record a passed review (reviewer agents only)
"""
import json, os, re, subprocess, sys
from pathlib import Path

BAD_FILES = re.compile(
    r"\.(csv|tsv|qif|ofx|qfx|qbo|qbb|xlsx?|numbers|pdf|sqlite3?|db|realm|zip|gz|tgz|7z|dmg|bak|backup|budgie|"
    r"p8|p12|pfx|pem|key|cer|mobileprovision|provisionprofile|log|ips|crash|har|env|envrc)(?![A-Za-z0-9])|(^|/)\.netrc$", re.I)
# Anything else is refused, so data can't hide in a .txt, .json or unnamed file.
GOOD_FILES = re.compile(
    r"\.(swift|py|sh|md|ya?ml|plist|entitlements|xcconfig|xcscheme|xcworkspacedata|pbxproj|strings|stringsdict|xcstrings|svg|metal)$|"
    r"(^|/)(Package\.resolved|\.gitignore|\.gitattributes|\.swift-version|LICENSE)$|\.xcassets/(.*/)?Contents\.json$|"
    r"^\.claude/settings\.json$|^\.githooks/[a-z-]+$|(^|/)Themes/[\w-]+\.json$", re.I)
CODE = re.compile(r"\.(swift|py|sh|metal)$|^\.githooks/", re.I)
CONFIG = re.compile(r"\.(plist|entitlements|xcconfig|xcscheme|xcworkspacedata|pbxproj|ya?ml|json|resolved|svg)$", re.I)
TESTS = re.compile(r"(^|/)(\w*Tests|FakeData)/.*\.swift$")
IMAGE = re.compile(r"\.xcassets/.*\.(png|jpe?g)$|\.icns$", re.I)
SECRET = [(n, re.compile(p, re.I if i else 0)) for n, p, i in [
    ("private key", r"-----BEGIN [A-Z ]*PRIVATE KEY", 0),
    ("AWS key", r"\bA(KIA|SIA)[0-9A-Z]{16}\b", 0),
    ("GitHub token", r"\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_\w{30,})", 0),
    ("API key", r"\bsk-[A-Za-z0-9_-]{20,}", 0),
    ("Plaid token", r"\b(access|public|link)-(sandbox|development|production)-[0-9a-f]{8}-", 1),
    ("Plaid-style key", r"(?<![0-9A-Za-z])([0-9a-f]{24}|[0-9a-f]{30})(?![0-9A-Za-z])", 0),
    ("hard-coded secret", r"(secret|token|passw(or)?d|passphrase|api_?key|client_?id)\w*[\"']?\s*(:\s*\w+\??\s*)?[:=]\s*[\"'][^\"'\s]{12,}[\"']", 1),
    ("hard-coded secret", r"[A-Z_]*(SECRET|TOKEN|PASSWORD|API_KEY|CLIENT_ID)\s*=\s*[^\s\"'$({]{12,}", 0),
]]
PII = [
    ("Social Security number", re.compile(r"(?<![\d-])\d{3}([- ])\d{2}\1\d{4}(?![\d-])")),
    ("account or routing number", re.compile(r"(account|acct|routing|iban|aba)[\w ]{0,12}[\"']?\s*(#|no\.?|number)?\s*[:=#]?\s*[\"']?[A-Z]{0,2}\d(-?\d){7,16}\b", re.I)),
    ("masked account number", re.compile(r"(\bending( in)?|\b[xX]{3,}|[*\u2022]{3,}|(?<!\w)\.{3})[ -]?\d{4}\b")),
    ("phone number", re.compile(r"(?<![\w.-])((\+?1[ .-])?(\(\d{3}\) ?|\d{3}[.-])\d{3}[.-]\d{4}|\+1\d{10})(?![\w-])")),
    ("home folder path", re.compile(r"/(Users|home)/(?!(runner|user|Shared)(/|$|[\"'\s]))[a-z][\w.-]+", re.I)),
]
EXPORT_MARK = re.compile(r"\"(account_id|transaction_id|item_id|mask|persistent_account_id)\"\s*:\s*\"[^\"]|<(STMTTRN|ACCTID|BANKID|TRNAMT)>|^!Type:|^OFXHEADER", re.I)
# Made-up data must follow a format real data won't match by accident:
#   dates in the year 2001 (tests and the fake data generator only), and names containing the word "Fake".
MONTH = r"(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?"
FULL_DATE = re.compile(rf"\b(\d{{4}}[-/.]\d{{1,2}}[-/.]\d{{1,2}}|\d{{1,2}}[-/.]\d{{1,2}}[-/.](\d{{4}}|\d{{2}})|20\d{{6}}|"
                       rf"{MONTH} \d{{1,2}}(st|nd|rd|th)?,? \d{{4}}|\d{{1,2}}[ -]{MONTH}[ -,]*\d{{2,4}})(?![\d.])", re.I)
DATE = re.compile(rf"{FULL_DATE.pattern}|\b(\d{{1,2}}/\d{{1,2}}|{MONTH} \d{{1,2}})\b", re.I)
FAKE_DATE = re.compile(r"\b2001-\d{2}-\d{2}\b")
FAKE = re.compile(r"\bfake\b", re.I)
START, END = r"(?:(?<=USD)|(?<![\w.]))", r"(?:(?=\s?(?:CR|DR|USD)\b)|(?![\w.]))"
AMOUNT = re.compile(START + r"(?!0+\.)\d[\d,_]*\.\d{2}" + END)
NUMBER = re.compile(START + r"\d[\d,_]*(\.\d+)?" + END)
WORDS = re.compile(r"[\"'][^\"']*[A-Za-z]{2}[^\"']*[\"']")
NAME_KEY = re.compile(r"\b(payee|merchant(_?name)?|vendor|description|memo|name|account(_?name)?)\\?[\"']?\s*[:=]\s*\\?[\"'](?![^\"']*\bfake\b)[^\"']*[A-Za-z]", re.I)
MONEY_KEY = re.compile(r"\b(amount|balance|cents|debit|credit|total|value)\\?[\"']?\s*[:=]\s*\\?[\"']?[-+$]*\d", re.I)
CONFIG_KEY = re.compile(r"\b(payee|merchant|vendor)\b", re.I)
# A whole number in a call, such as tx("Shop", 5432). Layout labels such as width: don't count.
CENTS = re.compile(r"([(,\[]\s*|[\"']\s*:\s*|\b\w*(amount|balance|cents|debit|credit|total)\s*:\s*)[-+]?\d[\d_]{2,}(?![\w.])", re.I)
ASSERT = re.compile(r"\b(XCTAssert\w*|precondition|assert)\(|#(expect|require)\(")
# "Checking 1,200", also as a list item, in bold, after a dash, or in a table row with more columns.
LIST_ROW = re.compile(r"^[\s|>*#-]*(\d+\s*[.)|]\s*)?[*`]*(?!(case|return)\b)[A-Za-z][\w '&.()/#*`-]*[\s|,;:=*>\t\u2013\u2014-]+"
                      r"[-+$\u2212(*]*(USD ?)?\$?(\d[\d,_]*\d(\.\d+)?|\d\.\d\d)\s?(CR|DR|USD)?([\s*`]*\|.*|[\s).,;*`]*)$")
NOT_LIST = re.compile(r"\b(is|are|version|macOS|iOS|Swift|Xcode)\s+\d+\W*$")
CLAUDE_LINK = re.compile(r"claude\.ai/\w|^Claude-Session:", re.I | re.M)
EMAIL = re.compile(r"[\w.+-]+@([\w-]+\.)+[A-Za-z]{2,}")
OK_EMAIL = re.compile(r"@(.*\.)?(example\.(com|org|net)|users\.noreply\.github\.com)$|^(noreply@(anthropic|github)\.com|git@github\.com)$", re.I)
DIGITS = re.compile(r"(?<![\w.])\d(?:[ -]?\d){12,}(?!\w)")
TEST_CARDS = {"4242424242424242", "4111111111111111"}
MANIFEST = re.compile(r"(^|/)(Package(@[^/]*)?\.swift|project\.pbxproj)$")
CHECKOUTS = Path(".build/release/SourcePackages/checkouts")
# Only places Xcode never compiles. It builds every Swift file in the app folders, even one Git ignores.
IGNORED_OK = re.compile(r"^(\.build/|DerivedData/|Budgie\.xcodeproj/(.*/)?xcuserdata/|tools/__pycache__/)|(^|/)\.DS_Store$|"
                        r"^\.claude/settings\.local\.json$")
INVENTORY = {
    "network": r"URLSession|URLRequest|NWConnection|NWListener|CFNetwork|CFStream|WKWebView|WebSocket|ASWebAuthentication|contentsOf:|AsyncImage|nw_connection|\bsocket\(|https?://|import Network|network\.(client|server)",
    "logging": r"\bprint\(|debugPrint\(|\bdump\(|NSLog|os_log|\bLogger\(|\blog(ger)?\.(\w+)\(|OSLog|fatalError\(|preconditionFailure\(|assertionFailure\(|MetricKit|Sentry|Crashlytics|privacy:\s*\.public",
    "export": r"\.write\(to|createFile|FileHandle|NSSavePanel|fileExporter|ShareLink|NSSharingService|NSPasteboard|UserDefaults|AppStorage|SceneStorage|NSUserActivity|CoreSpotlight|CSSearchable|AppIntent|NSAppleScript|UNUserNotification|CKRecord|encryptedValues",
    "dependencies": r"\.package\(|\.binaryTarget|XCRemoteSwiftPackageReference|shellScript|\.plugin\(|dlopen|\bProcess\(\)|PrivateCloudCompute|LanguageModelExecutor",
}
INVENTORY_FILES = re.compile(r"(^|/)(Package\.(swift|resolved)|Podfile|Cartfile|project\.pbxproj)$|\.entitlements$|Info\.plist$|\.xcconfig$|\.sh$")


def git(*a, raw=False):
    out = subprocess.run(["git", *a], check=True, capture_output=True).stdout
    return out if raw else out.decode("utf-8", "replace")


def luhn(d):
    t = [int(c) for c in reversed(d)]
    return sum(t[0::2] + [sum(divmod(2 * x, 10)) for x in t[1::2]]) % 10 == 0


def scan_line(s):
    hits = [n for n, r in SECRET + PII if r.search(s)]
    if any(not OK_EMAIL.search(m.group()) for m in EMAIL.finditer(s)):
        hits.append("email address")
    for m in DIGITS.finditer(s):
        g = re.split(r"[ -]", m.group())
        for i in range(len(g)):
            for j in range(i + 1, len(g) + 1):
                d = "".join(g[i:j])
                if 13 <= len(d) <= 19 and d[0] in "3456" and d not in TEST_CARDS and luhn(d):
                    hits.append("card number")
    return list(dict.fromkeys(hits))


def prose(p, lines):
    """Lines that hold text. In code, that is only comments and strings."""
    if CONFIG.search(p):
        return
    inside = comment = False
    for l in lines:
        marks = l.count('"""')
        was = comment
        if p.endswith((".swift", ".metal")) and not inside:
            for m in re.findall(r"/\*|\*/", re.sub(r"\"[^\"]*\"|(?<!:)//.*", "", l) if not comment else l):
                comment = m == "/*"
        if not CODE.search(p) or inside or was or comment or re.match(r"\s*(//|#|/?\*)", l):
            yield re.sub(r"^\s*(//+|/\*+)", "", l)
        else:
            yield from (m.group()[1:-1] for m in re.finditer(r"\"[^\"]*\"", l))
        inside ^= marks % 2 == 1


def unlabelled(l):
    """A 2001 row with a name and a number but no "Fake". Rows joined by \\n in one string count separately."""
    n = 0
    for part in [] if ASSERT.search(l) else l.split("\\n"):
        rest = FAKE_DATE.sub(" ", part)
        quotes = rest.count('"')
        words = " ".join(re.findall(r'"([^"]*)"', rest)) if quotes and quotes % 2 == 0 and not re.match(r'\s*"?2001-', part) else rest
        n += bool(rest != part and not FAKE.search(part) and re.search("[A-Za-z]{2}", words) and NUMBER.search(rest))
    return n


def scan_rows(p, text):
    """Find bank-style rows. Lines are judged alone first, then the file as a whole."""
    found, dated, named = [], 0, 0
    lines = text.splitlines()
    if TESTS.search(p):
        if sum(map(unlabelled, lines)) >= 3:
            found.append((p, 0, "made-up rows without the word Fake"))
        lines = [FAKE_DATE.sub(" ", l) for l in lines]
    for i, l in enumerate(lines, 1):
        rest = DATE.sub(" ", l)
        if FULL_DATE.search(l) and AMOUNT.search(rest):
            found.append((p, i, "a date and an amount, like a bank row"))
        dated += bool(DATE.search(l) and NUMBER.search(rest) and re.search(r"[A-Za-z]{2}", rest))
        if FAKE.search(l):
            continue
        named += bool(WORDS.search(l) and (AMOUNT.search(l) or CENTS.search(l) and not ASSERT.search(l)))
    listed = sum(bool(LIST_ROW.search(re.sub(r"([^\w])\1{3,}", r"\1\1\1", l))) for l in prose(p, lines) if not (FAKE.search(l) or NOT_LIST.search(l)))
    text = "\n".join(lines)
    real = "\n".join(l for l in lines if not FAKE.search(l))
    if dated >= 3:
        found.append((p, 0, "several lines with a date and a number"))
    if named >= 3 or listed >= 3:
        found.append((p, 0, "a list of names and amounts"))
    if len(DATE.findall(text)) >= 3 and len(AMOUNT.findall(text)) >= 3:
        found.append((p, 0, "several dates and amounts, like a bank export"))
    keys = NAME_KEY.findall(text) + (CONFIG_KEY.findall(text) if CONFIG.search(p) else [])
    if len(keys) >= 3 and len(MONEY_KEY.findall(text)) >= 3:
        found.append((p, 0, "several named amounts, like a data export"))
    if not CODE.search(p) and len(AMOUNT.findall(real)) >= 3:
        found.append((p, 0, "several amounts in a file that isn't code"))
    return found


def scan_text(p, text):
    found = []
    for i, line in enumerate(text.splitlines(), 1):
        found += [(p, i, h) for h in scan_line(line)]
        if EXPORT_MARK.search(line):
            found.append((p, i, "bank export format"))
    return found + scan_rows(p, text)


def scan_files(paths, read):
    found = []
    for p in paths:
        found += [(p, 0, "file name contains " + h) for h in scan_line(p)]
        if IMAGE.search(p):
            continue
        if BAD_FILES.search(p):
            found.append((p, 0, "file type that can hold financial data or secrets"))
            continue
        if not GOOD_FILES.search(p):
            found.append((p, 0, "file type not on the allowed list in tools/guard.py"))
            continue
        data = read(p)
        if b"\0" in data:
            found.append((p, 0, "binary file"))
            continue
        found += scan_text(p, data.decode("utf-8", "replace"))
    return found


def zlist(*a):
    return [x for x in git(*a).split("\0") if x]


def scan_tree(paths, tree):
    """Scan these paths as they are in a tree-ish. An empty tree-ish means the index."""
    listing = zlist("ls-tree", "-r", "-z", tree) if tree else zlist("ls-files", "-s", "-z")
    modes = {l.split("\t", 1)[1]: l[:6] for l in listing}
    special = [(p, 0, "symlink or submodule") for p in paths if modes.get(p) in ("120000", "160000")]
    return special + scan_files([p for p in paths if modes.get(p) != "160000"],
                                lambda p: git("show", f"{tree}:{p}", raw=True))


def base(rev):
    r = subprocess.run(["git", "rev-parse", "-q", "--verify", rev + "^1"], capture_output=True, text=True)
    return r.stdout.strip() or git("hash-object", "-t", "tree", "/dev/null").strip()


def changed(rev, flt):
    span = [base(rev), rev] if rev else ["--cached"]
    return zlist("diff", *span, "--name-only", f"--diff-filter={flt}", "--no-renames", "-z")


def scan(everything=False):
    return scan_tree(zlist("ls-files", "-z") if everything else changed("", "d"), "")


def scan_message(text):
    text = re.split(r"(?m)^# -+ >8 -+$", text)[0]
    link = [("commit message", 0, "link to a Claude session or project")] if CLAUDE_LINK.search(text) else []
    return link + scan_text("commit message", text)


def scan_commit(c):
    found = scan_tree(changed(c, "d"), c) + scan_message(git("log", "-1", "--format=%B", c))
    who = git("log", "-1", "--format=%an <%ae>%n%cn <%ce>", c)
    return found + [("commit author", 0, h) for h in scan_line(who.replace("\n", " "))]


def hidden(p):
    d, n = os.path.split(p)
    return os.path.join(d, "(name hidden)" + os.path.splitext(n)[1])


def report(found):
    for p, i, why in found:
        shown = hidden(p) if why.startswith("file ") else p
        print(f"BLOCKED {shown}{':' + str(i) if i else ''}: {why}", file=sys.stderr)
    if any(p == "commit author" for p, _, _ in found):
        print("Use your GitHub no-reply address: git config user.email ID+NAME@users.noreply.github.com", file=sys.stderr)
    if found:
        print("If this is made-up data, see \"Fake data\" in docs/spec.md. Don't loosen the scan.", file=sys.stderr)
        print("Values are hidden on purpose. If this may be real data, do not ask Claude to open the file.", file=sys.stderr)
    return 1 if found else 0


def show(rev):
    """Print a change without ever printing removed data that the scan would block."""
    if report(scan_commit(rev) if rev else scan()):
        return 1
    print("tree:", git("rev-parse", rev + "^{tree}").strip() if rev else git("write-tree").strip())
    for p in changed(rev, "D"):
        print("deleted, content not shown:", hidden(p))
    old = base(rev) if rev else "HEAD"
    span = [old, rev] if rev else ["--cached"]
    for p in changed(rev, "d"):
        if IMAGE.search(p):
            print("IMAGE, a person must look at it:", p)
        elif p in changed(rev, "MT") and scan_tree([p], old):
            print(f"== {p}: the old version is blocked, so only the new version is shown")
            print(git("show", f"{rev}:{p}"))
        else:
            print(git("diff", *span, "--no-ext-diff", "--no-textconv", "--text", "--no-renames", "--", p))
    return 0


def pre_push(lines):
    bad = 0
    for l in lines:
        sha = l.split()[1]
        if not sha.strip("0"):
            continue
        for c in git("rev-list", "--reverse", sha, "--not", "--remotes").split():
            t = git("rev-parse", c + "^{tree}").strip()
            bad |= report(scan_commit(c)) or require("commit", t, "commit-reviewer", f"Review commit {c}, tree {t}.")
    return bad


def hook(cmd):
    """Claude Code PreToolUse check: refuse git commands that skip the hooks."""
    cmd = cmd.replace("\\\n", " ")
    bare = re.sub(r"<<-?\s*['\"]?(\w+)['\"]?([^\n]*)\n.*?^\s*\1\b", r" \2 ", cmd, flags=re.S | re.M)
    bare = re.sub(r"'[^']*'|\"(\\.|[^\"\\])*\"", " ", bare)
    skip = "git" in cmd and (re.search(r"--no-v", cmd) or re.search(r"\bcommit\b[^;&|\n]*\s-[aeiopqsuvz]*n", bare)
                             or re.search(r"core\.hookspath(?![= ]\.githooks\b)", cmd, re.I))
    if skip:
        print("Blocked: this skips Budgie's commit checks.", file=sys.stderr)
    return 2 if skip else 0


def dirty():
    out = zlist("status", "--porcelain", "--untracked-files=all", "--ignored", "-z")
    left = [l for l in out if not (l[:2] == "!!" and IGNORED_OK.search(l[3:]))]
    if left:
        print("BLOCKED: commit or remove local files before building:", *sorted({hidden(l[3:]) for l in left}), sep="\n  ", file=sys.stderr)
        return 1
    files = zlist("ls-files", "-z")
    root = Path.cwd().resolve()
    for p in files:
        if MANIFEST.search(p):
            text = git("show", ":" + p)
            project = p.endswith(".pbxproj")
            home = root / (Path(p).parent.parent if project else Path(p).parent)
            pat = r"\b(?:relativePath|path) = \"?([^\";]+)" if project else r"\bpath:\s*\"([^\"]+)"
            if not project and re.search(r"\bpath:\s*(?!\")\S", text):
                print(f"BLOCKED: {p} has a path this check can't read. Use a plain string.", file=sys.stderr)
                return 1
            for x in re.findall(pat, text):
                full = os.path.normpath(home / x)
                if x[0] in "/~" or os.path.commonpath([full, root]) != str(root):
                    print(f"BLOCKED: {p} uses code from outside this repo.", file=sys.stderr)
                    return 1
    return packages()


def same(url):
    return re.sub(r"(\.git)?/*$", "", url.strip()).lower()


def packages(show=False):
    """Every declared package must be pinned, with its exact source on disk, unmodified, so it can be read."""
    errors, pins = [], []
    files = zlist("ls-files", "-z")
    for f in files:
        if f.endswith("Package.resolved"):
            data = json.loads(git("show", ":" + f))
            pins += data.get("pins") or data.get("object", {}).get("pins") or []
    known = {same(p.get("location") or p.get("repositoryURL") or "") for p in pins}
    for f in filter(MANIFEST.search, files):
        text = git("show", ":" + f)
        urls = re.findall(r"repositoryURL = \"([^\"]+)", text) or re.findall(r"\.package\(\s*(?:name:[^,]*,\s*)?url:\s*\"([^\"]+)\"", text)
        declared = len(re.findall(r"\.package\(|isa = XCRemoteSwiftPackageReference", text))
        local = len(re.findall(r"\.package\(\s*(?:name:[^,]*,\s*)?path:\s*\"", text))
        if len(urls) + local != declared:
            errors.append(f"{f} declares a package in a form this check can't read. Use a plain url: or path: string.")
        if ".binaryTarget" in text:
            errors.append(f"{f} uses a binary target, which can't be inspected.")
        errors += [f"{u} is not pinned. Commit Package.resolved." for u in urls if same(u) not in known]
    for pin in pins:
        url, rev = pin.get("location") or pin.get("repositoryURL") or "", pin.get("state", {}).get("revision")
        name = same(url).rsplit("/", 1)[-1] or "?"
        src = next((d for d in CHECKOUTS.glob("*") if d.name.lower() == name), None)
        if not (src and url.startswith("https://") and rev and exact(src, rev)):
            errors.append(f"can't inspect the exact source of package {name}.")
        elif show:
            print(f"[package] {name} {rev} {src}")
            for m in src.glob("Package*.swift"):
                if ".binaryTarget" in m.read_text(errors="replace"):
                    print(f"[binary target] {m}: fail unless the app doesn't use it")
    for e in errors:
        print("BLOCKED:", e, file=sys.stderr)
    if errors:
        print("Fetch sources with: xcodebuild -resolvePackageDependencies -project Budgie.xcodeproj -scheme Budgie "
              "-derivedDataPath .build/release", file=sys.stderr)
    return 1 if errors else 0


def exact(src, rev):
    """True only if this folder is its own Git checkout at rev, with nothing changed, hidden or missing."""
    def run(*a):
        r = subprocess.run(["git", "-C", str(src), *a], capture_output=True, text=True)
        return r.stdout if r.returncode == 0 else None
    flags, subs = run("ls-files", "-v"), run("submodule", "status", "--recursive")
    return (run("rev-parse", "--show-prefix") == "\n" and (run("rev-parse", "HEAD") or "").strip() == rev
            and run("status", "--porcelain", "--untracked-files=all", "--ignored") == ""
            and flags is not None and all(l.startswith("H ") for l in flags.splitlines())
            and subs is not None and not re.search(r"^[-+U]", subs, re.M))


def record(kind, h):
    return Path(git("rev-parse", "--git-common-dir").strip()).resolve() / "budgie-reviews" / f"{kind}-{h}"


def head():
    return git("rev-parse", "HEAD").strip()


def run_reviewer(name, prompt):
    """Used when a person runs git or the build outside Claude Code."""
    # Git exports these to hooks. The reviewer must see the same index, including for `git commit -a`.
    tools = "Read,Grep,Glob,Bash(python3 tools/guard.py *)"
    if name == "build-reviewer":
        tools += ",Bash(git diff *),Bash(git log *)"
    try:
        subprocess.run(["claude", "-p", prompt, "--agent", name, "--permission-mode", "dontAsk",
                        "--allowedTools", tools], timeout=900)
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        print(f"Reviewer did not finish: {type(e).__name__}", file=sys.stderr)


def require(kind, h, name, prompt):
    if record(kind, h).exists():
        return 0
    if not os.environ.get("CLAUDECODE"):
        print(f"Running {name}...", file=sys.stderr)
        run_reviewer(name, prompt)
        if record(kind, h).exists():
            return 0
    print(f"BLOCKED: no passed {name} review for {h}.\n"
          f"Claude: run the {name} agent on {h}, fix what it finds, then retry. Never record approval yourself.",
          file=sys.stderr)
    return 1


def main(a):
    if a[:1] == ["hook"]:
        return hook(json.load(sys.stdin).get("tool_input", {}).get("command", ""))
    os.environ["GIT_LITERAL_PATHSPECS"] = "1"
    os.chdir(git("rev-parse", "--show-toplevel").strip())
    cmd = a[0] if a else ""
    if cmd == "scan":
        return report(scan("--all" in a))
    if cmd == "message":
        return report(scan_message(Path(a[1]).read_text(errors="replace")))
    if cmd == "scan-commits":
        return max([0] + [report(scan_commit(c)) for c in git("rev-list", a[1]).split()])
    if cmd == "show":
        return show(a[1] if len(a) > 1 else "")
    if cmd == "pre-push":
        return pre_push(sys.stdin.read().splitlines())
    if cmd == "pre-commit":
        who = git("var", "GIT_AUTHOR_IDENT") + git("var", "GIT_COMMITTER_IDENT")
        if report(scan() + [("commit author", 0, h) for h in scan_line(who.replace("\n", " ")) if h == "email address"]):
            return 1
        t = git("write-tree").strip()
        return require("commit", t, "commit-reviewer", f"Review staged tree {t}.")
    if cmd == "packages":
        return packages(True)
    if cmd == "inventory":
        for p in git("ls-files", "-z").split("\0"):
            if not p or p in ("tools/guard.py", "tools/test_guard.py") or IMAGE.search(p):
                continue
            if INVENTORY_FILES.search(p):
                print(f"[config] {p}")
            data = git("show", "HEAD:" + p, raw=True)
            for i, l in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
                for k, r in INVENTORY.items():
                    if re.search(r, l):
                        print(f"[{k}] {p}:{i}: {l.strip()[:160]}")
        return 0
    if cmd == "build-check":
        if dirty():
            return 1
        return report(scan(True)) or require("build", head(), "build-reviewer", f"Review commit {head()} before a real build.")
    if cmd == "approve" and len(a) == 3 and a[1] in ("commit", "build"):
        if a[1] == "build":
            ok = [head()]
        else:
            ok = [git("write-tree").strip()] + git("log", "--format=%T", "HEAD", "--not", "--remotes").split()
        now = a[2]
        if now not in ok:
            print("BLOCKED: the code changed since that review. Review it again.", file=sys.stderr)
            return 1
        if report(scan(a[1] == "build")) or (a[1] == "build" and dirty()):
            return 1
        r = record(a[1], now)
        r.parent.mkdir(exist_ok=True)
        r.write_text(head() + "\n" if a[1] == "build" else "ok\n")
        if a[1] == "build":
            (r.parent / "last-build").write_text(now + "\n")
        print("Recorded", a[1], "review for", now)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
