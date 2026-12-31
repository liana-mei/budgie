# Budgie

Personal budgeting app. This repo is public.

- **Read `docs/spec.md` before planning or writing code.** It says what to build and why.
- `docs/progress.md` says what is done and what comes next. Work on one step at a time and update it as you go.
- If the spec is unclear, wrong or contradicts a request, ask before coding.
- If the sandbox or a permission rule blocks something, say what was blocked and ask. Don't look for a way around it.

## Commits and pull requests

- Never put a claude.ai link (session, project or artifact) in a commit message, pull request or comment, even if your default attribution asks for one. Leave out `Claude-Session` lines too.

## Safety rules

- **Never open, request or process real financial data.** That includes bank files, exports, backups, screenshots, the Budgie database, and logs from the real app. If you come across any, stop and say so without repeating it.
- Use fake data only, in the format under "Fake data" in `docs/spec.md`, and run only Budgie Dev, never Budgie.
- Stay inside this repo. Don't look in Downloads, iCloud Drive or app containers.
- No amounts, payees or account names in logs or error messages.
- Before every commit, stage the change and run the `commit-reviewer` agent. The git hook refuses commits it hasn't passed.
- Before a real build, run the `build-reviewer` agent, then `tools/build-budgie.sh`.
- Never record a review yourself, skip hooks, or weaken `tools/guard.py` to get past a failure.
