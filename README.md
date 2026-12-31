# budgie
local budgeting app to keep my financial information away from AI while doing wealth and spend tracking


## Safeguards

Run this once after cloning:

```sh
git config core.hooksPath .githooks
```

- **Every commit** is scanned on your machine for data files, secrets and personal details. Only if the scan is clean does an AI reviewer read the change.
- **Every real build** goes through `tools/build-budgie.sh`, which needs a passed review of network, logging, export and dependency code.

- **Every push** repeats those checks for each commit that isn't on GitHub yet.

Commits made outside Claude Code need the `claude` command installed and signed in.

These checks catch mistakes, not determined bypasses. A person can skip hooks or build straight from Xcode, a Claude session could record a false approval, and the scan can still miss data. It does not catch names or balances written in a sentence, one or two rows without cents, amounts with no names, whole-dollar lists in settings files, amounts of one or two digits in code, lists in layouts it doesn't recognise, or real data relabelled as fake. The GitHub check runs after a push, so it can detect a leak but not prevent one.
