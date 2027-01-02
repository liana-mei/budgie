# Budgie spec

Budgie is a native Mac app with a double-entry ledger, YNAB-style budgeting and net worth tracking. Real data stays on your devices and in your private iCloud, with Plaid as an optional bank feed.

This file is the source of truth for what to build. If code and spec disagree, stop and ask.

## Decisions

- Native Swift; Mac first, then iPhone. Built from scratch.
- Code is written on a Mac with the Claude Code settings below, and only ever sees fake data.
- No AI touches real data except on-device models. Plaid and iCloud are allowed.
- YNAB-style budgeting. Investment accounts track balances only at first.
- CSV import first, Plaid later.
- Old transactions are imported and categorized to understand past spending, but not budgeted.
- Payee cleanup and scheduled transactions are included. Category targets are not.
- No paid Apple Developer account at the start, so iCloud sync waits until Phase 6.
- The repo is public. Every commit is reviewed for security and personal data, and every real build for network, logging, export and dependencies.

## Privacy boundary

Written instructions tell Claude what to avoid, but they don't block anything. The plan adds real blocks around them. Even so, on a shared Mac user account the result is strong protection against accidents, not a guarantee.

| Claude works with | Off limits to Claude |
| --- | --- |
| This repo: code, tests, theme, no data files | Budgie, the real app |
| Budgie Dev: its own app ID, storage and iCloud space | Budgie's database and Keychain items |
| The fake data generator | Bank CSVs, exports and backups |

Reviewed code crosses from left to right. Financial data never crosses back.

### What the app does

- **Two separate apps.** Budgie Dev runs only on fake data. Budgie holds the real data. They have different app IDs, storage and iCloud spaces.
- **Protected storage.** The real database stays in Budgie's app container. macOS [asks you before another app opens it](https://developer.apple.com/documentation/xcode/protecting-local-app-data-using-containers.md). Always answer no for your terminal, editor or Claude.
- **Encrypted files.** The ledger and its backups are encrypted whenever they are on disk. See [Encryption](#encryption).
- **No amounts or payees in logs, crash notes or error messages.** Problem reports use a redacted export.
- **No analytics or third-party crash reporting.** Any network code sits in one small, separately reviewed module.
- **Git ignores CSV, database and backup files,** and a pre-commit check rejects them.

### Claude Code settings

An allowlist is safer than listing secret folders, because a forgotten folder is still blocked. Put this in `~/.claude/settings.json`, outside the repo. It applies to all your projects.

```json
{
  "permissions": {
    "blockReadsOutsideWorkingDirectories": true,
    "blockWritesOutsideWorkingDirectories": true,
    "disableBypassPermissionsMode": "disable",
    "deny": [
      "Read(~/Downloads/**)",
      "Read(~/Library/Containers/**)",
      "Read(~/Library/Group Containers/**)",
      "Read(~/Library/Mobile Documents/**)",
      "mcp__computer-use__*"
    ]
  },
  "sandbox": {
    "enabled": true,
    "failIfUnavailable": true,
    "allowUnsandboxedCommands": false,
    "network": { "strictAllowlist": true }
  }
}
```

- The [read block](https://code.claude.com/docs/en/settings-reference#permissions-blockreadsoutsideworkingdirectories) limits Claude's file tools to the repo. With the sandbox on, it covers shell commands too.
- The deny rules are a second layer for the most sensitive folders.
- Xcode builds may need extra folders or hosts allowed. This is untested on a Mac. Don't fix failures by excluding `xcodebuild` from the sandbox, because a build can run any script.

### Reviewers

| Reviewer | Runs | Checks |
| --- | --- | --- |
| Local scan | Before every commit and push | Data files, secrets, bank-style rows and personal details. It never prints what it found. |
| Commit reviewer (AI) | After the scan passes | Security, leaks, realistic personal data, weakened safeguards |
| Build reviewer (AI) | Before the real app is built | Network, logging, export, dependencies, models and permissions |

The scan runs first because the AI reviewer reads the change. Anything the scan catches never reaches Claude. It can still miss a name or balance in a sentence, one or two rows without cents, amounts with no names, whole-dollar lists in settings files, amounts of one or two digits in code, lists in layouts it doesn't recognise, or real data relabelled as fake. Any edit after a review cancels that review.

You can bypass both by skipping Git hooks or building straight from Xcode. In Phase 0, the Release build in Xcode gets the same check.

### Fake data

Tests need many transactions, but the scan blocks anything shaped like bank rows. Made-up data passes only in a format real data won't match by accident:

- It lives in a `Tests` or `FakeData` folder, in Swift code.
- Every date is in the year 2001, written like `2001-01-31`.
- Every payee, account or category name contains the word "Fake", such as "Fake Grocer", on the same line as its amount.

Budgie Dev moves this data to the twelve months up to today when it makes it, or to the 15th if today is earlier, so there is always a month under way. The recent dates exist only in the running app and the files it saves, never in the code.

Card numbers, account numbers, emails and phone numbers stay blocked even in this format. Only listed file types can be committed, so data files such as `.txt` and `.json` are refused wherever they are. Never relabel real data to fit.

### What these can't stop

Anthropic's docs say plainly that the sandbox ["isn't a security boundary"](https://code.claude.com/docs/en/sandboxing.md).

| Gap | What to do |
| --- | --- |
| The real app runs code Claude wrote, with full access to your data | Review changes to networking, logging, export and dependencies before building Budgie |
| You paste a real CSV, screenshot or error into a chat | Reproduce the problem with fake data |
| Tool servers, hooks and commands you type after `!` run [outside the sandbox](https://code.claude.com/docs/en/sandbox-reference.md#what-runs-outside-the-sandbox) | Add none that can read your files |
| Screen control sees whatever is open | Keep it off, or quit Budgie first |
| Your terminal or editor has Full Disk Access or [System & App Protection Override](https://support.apple.com/149699) | Remove it; it bypasses the macOS prompt |
| Claude is connected to finance accounts | Disconnect them. |
| Other AI apps on the Mac | These settings cover Claude Code only |

## Ledger

Every transaction is a set of lines that sum to zero, and an unbalanced transaction can't be saved. Amounts are whole cents, never decimals. The spec assumes US dollars only.

Each line names an account, a category, or both:

| Line type | Names | Example |
| --- | --- | --- |
| Real account | Account | Checking, Visa, 401(k) |
| Spending or income | Category | Groceries, Salary |
| Transfer out of the budget | Both | Brokerage + Investing category |

The third type is what lets double entry and YNAB-style budgeting share one set of records. Moving $500 to a brokerage isn't spending, because net worth is unchanged. It does use up budget money, so it needs a category.

### Worked entries

Positive amounts add to an account or record spending. Negative amounts reduce an account or record income.

| Event | Lines |
| --- | --- |
| Paycheck | Checking +3,000 · Salary −3,000 |
| Split purchase on a card | Visa −120 · Groceries +90 · Household +30 |
| Card payment | Checking −250 · Visa +250 |
| Invest $500 | Checking (fake) −500 · Brokerage +500 (Investing) |
| Brokerage value rises $80 | Brokerage (fake) +80 · Market change −80 |
| Refund on a card | Visa +40 · Clothing −40 |

### Accounts

| Group | Types | In the monthly budget? |
| --- | --- | --- |
| Cash | Checking, savings, cash | Yes |
| Credit | Credit cards | Yes, with a payment category |
| Tracking | 401(k), brokerage, loans, property | No, net worth only |

- **Investments are balances only at first.** You enter a new balance and the app posts the difference to Market change. Contributions are recorded as transfers, so they aren't counted as gains.
- **401(k) limit:** payroll contributions never pass through your bank. Unless you enter them, they will look like market gains.
- **Same-day order.** A transaction typed in by hand also records the moment it was entered. It isn't shown. It puts same-day transactions in order, and one without it, such as a bank import, still works.
- **Money moving back into the budget** from a tracking account needs a category too. Using Investing puts it back in that category.
- **Opening balances** use a built-in "Opening balance" category, which never counts as income.
- **Cards and loans** ask what you owe as a plain number, with no minus sign.
- **An account's type is fixed** once it is added. Its name can change, and it can be archived and brought back. No two accounts share a name.
- **A balance update** can't be dated in the future, or before the account's last recorded balance.
- **One paying account per purchase.** A purchase paid half cash and half card is entered as two transactions. Otherwise the app can't tell which category the card owes for.
- **Accounts and categories are archived or merged, never deleted,** so old transactions always point to something.

### Entering transactions

- You type straight into a row of the register. Tab moves between fields, and Tab from the last one saves the row and starts the next. A new row starts with today's date. The row that opens after you save one starts with the date of the one you saved. Return saves, Escape cancels, and Command-Z undoes adding, editing and deleting until you quit.
- Double-clicking a row opens it at the payee, or at the category if that is what you double-clicked. An uncategorized row opens with an empty category box. Left empty, it stays uncategorized.
- Right-clicking the headings, or the button at their right end, chooses which columns show. One account's register and All Transactions each remember their own. The date and amounts always stay, and Source is hidden at first. While a row is edited, boxes for hidden columns appear under it, except an empty memo.
- Amounts have Outflow and Inflow columns. A display setting switches to one column with plus and minus. The money columns start wide enough for the largest amount in the register, and the text columns share what is left.
- A transfer shows as ⇄ and the other account's name. Typing "transfer" still finds them.
- Dates are shown in the format typed in Settings, such as `mm/dd/yy` or `dd mmm yyyy`. Typed dates are read in the same order, so the day comes first if the format puts it first. Saved data and file names always use `yyyy-mm-dd`.
- The category field suggests existing categories as you type, with "+ New Category" last. That opens a panel on the right to set where the category is nested and its color, then returns you to the row.
- Settings has three tabs: Display, Categories and Saves. Saves holds exports and backups.
- Times show in 12 or 24 hours, as chosen in Display. Until then they follow the Mac. File names always use 24 hours.
- Category names show as colored badges. Display settings can switch them to colored dots beside the name. The row being edited shows them the same way.
- Display settings can replace the 12 standard category colors with your own list of hex codes, of any length. Categories keep the color they have until it is changed.
- Opening a category shows how many transactions use it, and the earliest and most recent dates. Ones inside it aren't counted.
- The Categories tab in Settings renames, reorders, colors and nests categories. Archiving one takes everything inside it along. Income and spending categories can't go inside each other, and two categories can share a name only in different places. A nested category uses the color of the one it is inside unless it has its own or is set to no color. Nesting has no fixed limit.

### Reconciliation

1. Enter the statement date and ending balance.
2. Tick off cleared lines until the difference is zero, or post a visible adjustment.
3. The app locks those lines and stores the statement balance.

Editing a locked line needs an explicit unlock. The app rechecks stored statement balances after every import and sync, and flags any account that has drifted.

Each side of a transfer clears separately, because the two banks post on different days.

### Encryption

The ledger and every backup are compressed, then encrypted with AES-256. The database is readable only in memory, and each save replaces the whole encrypted file. A random key does this.

- **On this Mac,** the security chip (Secure Enclave) unlocks the key, so there is nothing to type. Copied to another Mac, the files can't be opened this way.
- **Anywhere else,** a 24-character recovery code unlocks it. The app shows a code once and never saves it. Every encrypted file carries a copy of the key that only the code opens, so any one file and the code are enough. The first code is added to backups that already exist. Settings can make a new code later. Backups made before that keep the code they had, so a new code doesn't shut out someone who has the old one and an old backup.
- **If this Mac can't unlock the ledger,** the app asks for the code or an encrypted export. It never starts an empty ledger in its place. Starting again from an export makes a new key and moves the old files into one folder.
- **What it doesn't stop:** someone using your unlocked Mac, or a harmful app that gets into Budgie's container and asks the chip itself. The Keychain would also check which app is asking, but it refuses a rebuilt app with no Apple account behind it. The key can move there once the app is signed.
- **Each device has its own key.** Sync sends records, not files, so devices never share one.

### Backup and export

Backups exist from the first release, because iCloud sync arrives late and is not a backup. The app makes an automatic daily backup inside its own protected storage, encrypted like the ledger, plus a passphrase-encrypted export you can restore from. A plain CSV export, with a warning, comes later. The last 30 daily backups are kept, and the last 5 made just before a restore. A copy from before each database upgrade is always kept. So is a daily backup dated after today, which means the clock was wrong. It is renamed, so the real day still gets its own. Backup, export and restore are in Settings, which opens in the main window from a link at the bottom of the sidebar. The list of backups shows when each was made. An export's suggested name is the ledger's name, date and time, such as `Fake Ledger-2001-01-31-165230.budgie`. The daily backup protects against mistakes, not a lost Mac, so the app reminds you to save an encrypted export elsewhere.

## Budgeting

The budget is calculated from the ledger plus one stored number per category per month: the amount you assigned. Every other figure is derived, so sync can't put the budget out of balance.

### Monthly rules

- **Available** = carried over + assigned − spent.
- **Ready to Assign** = last month's remainder + income − assigned − last month's cash overspending. Money assigned to future months is also subtracted from today's figure.
- **Positive balances** roll into the next month.
- **Cash overspending** resets the category to zero and [reduces next month's Ready to Assign](https://support.ynab.com/en_us/when-the-month-rolls-over-a-guide-rkyyd6qC9.md).
- **Card overspending** becomes card debt. It [doesn't roll over](https://support.ynab.com/en_us/credit-card-overspending-an-overview-HkMGpSbJs.md), and the card's payment category shows as underfunded.
- **Income stays split by source** (salary, interest, and so on) for the charts, but all of it feeds one Ready to Assign.

### Credit cards

Each card gets a payment category that holds the cash set aside for the bill.

| Event | Payment category |
| --- | --- |
| Purchase from a funded category | Rises by the purchase |
| Purchase beyond what's available | Rises only by the funded part |
| Refund to a category | Falls by the refund |
| Payment to the card | Falls by the payment |
| Cashback recorded as income | Falls by the cashback |
| Existing debt when you start | Unchanged; you assign money to it |

- When cash and card spending overspend the same category, cash is treated as funded first.
- If several cards share the overspending, it is divided in proportion to their spending.
- If a payment category goes negative, it is treated as cash overspending.

### Worked month

You earn $3,000. You assign $400 to Groceries, $100 to Dining and $500 to Investing. You then:

- spend $60 cash and $200 by card on groceries
- spend $150 by card on dining
- move $500 to a brokerage
- pay the card $250

| At month end | Amount |
| --- | --- |
| Checking (fake) | $2,190 |
| Card owed (fake) | $100 |
| Ready to Assign (fake) | $2,000 |
| Groceries available (fake) | $140 |
| Dining available | −$50 (card overspending) |
| Set aside for the card (fake) | $50 |

Next month Dining restarts at $0. The card still owes $100 with $50 set aside, so the app shows it is $50 short.

### The check that must always hold

Cash in budget accounts = Ready to Assign + all category balances + card overspending + all card payment balances.

Here that is 2,000 + 140 − 50 + 50 + 50 = 2,190. These formulas also held across 18,000 randomly generated months of fake activity, including refunds, overpayments and two cards. The app will run the same check in its test suite and after every sync.

### Past and future months

- **Future months** can be assigned now. Expected income isn't counted until it arrives.
- **Past months** can be edited. Changes carry forward, and the app previews what would move before you confirm.
- **Start month:** the budget begins in the month its ledger is created, and the whole month counts. Anything already spent that month shows as overspent until money is assigned to it. The cash in budget accounts before that month becomes Ready to Assign. Earlier transactions are categorized like any others, by rules, history, the local model and bulk edits, and they feed the spending, income and net worth charts. They have no assigned amounts or overspending.
- **Reset Budget,** a button in Settings, starts the budget again from the current month, by the same rules. It clears every assigned amount, and what was left over or overspent in earlier months. Transactions and their categories stay as they are.
- **Every category can hold money,** whatever it is nested in. One with others inside it also shows the total for all of them, and can be given money of its own while its "Other" line is listed.
- **Uncategorized spending** has its own row, which shows as overspent until it is given a category. Money can't be assigned to it.

### The Budget screen

- The sidebar lists Budget and All Transactions, then a line, then net worth and the accounts.
- It shows one month at first. Three months, the last 12 months or this year can be shown instead, either as a set of columns for each month or added up. Added up, Available is what is left now. Months before the budget started show only what was spent. Arrows go back to the start of the budget and up to a year ahead.
- Each category has Assigned, Spent and Available. One with others inside it shows their total together with its own. Its own amounts are on a line called "Other" inside it, shown only if it was used in those months or still holds money.
- Ready to Assign is always today's figure, whichever month is shown.
- Amounts are typed straight into Assigned. Command-Z takes a change back, and resetting the budget too.
- Cards have their own part, with a warning when less is set aside than the card owes.
- An archived category is listed only in months where it was used or still holds money.

### Scheduled transactions

Rent, subscriptions and paychecks can repeat on a schedule. They appear as upcoming and affect no balance until their date. When the bank's version arrives, it is matched to the scheduled one.

## Import, payees and categorization

CSV and Plaid feed the same pipeline, so adding Plaid later doesn't change the ledger.

1. **Read** the file with a saved column mapping for each bank.
2. **Store** each bank row unchanged, separate from your edits.
3. **Remove duplicates**, including identical rows in overlapping files. Two genuine $5 coffees on the same day both survive.
4. **Match** transfers, scheduled items and pending charges. Uncertain matches wait for your approval.
5. **Clean the payee**, for example "SQ \*BLUE CUP 0423" to "Blue Cup". The original text is kept.
6. **Categorize**, then place everything in the To Review section.

How importing a CSV file works:

- You choose a file, and a window shows how each row will be read and what will happen to it. The columns are guessed and can be corrected. The layout is saved for that account. Amounts can be in one column or two, and money in and out can be swapped for banks that show spending as a plus.
- Rows with no clear date or amount are listed as left out, never skipped quietly. The window also says when there is nothing new to import. There is a warning if new transactions are from before the account's opening balance, because the balance will change.
- Imported transactions count at once, in a built-in "Uncategorized" category.
- **Duplicates** are found by account, date, payee, amount and whether it is pending. The second of two identical rows in a file counts as number 2, so both survive, and both are recognised in the next file. A transaction you edited or deleted isn't imported again.
- **Pending transactions** work like scheduled ones. They show as upcoming, at the top of the register, and count toward no balance. The final version takes a pending one's place by itself only if the account and amount are the same, the payee is the same or one name is the start of the other, and it is dated up to a week later. Between look-alikes, the closest names are paired first, then ones on the same day, then the oldest with the oldest. Your own changes to it stay. One that changed too much, such as by a tip, can be matched to its final version by hand.
- **Reviewing:** everything imported and settled waits for you to approve it. It counts in the budget and balances meanwhile. All Transactions lists Pending, then To Review, then the rest of the ledger. The sidebar shows the number to review beside it, when there are any. They can be approved one at a time, several at once, or all together. Choosing a category also approves. Pending transactions are never up for review. One column at the far left marks both: a clock for pending, and a dot for to review. Pointing at the dot turns it into a check mark, and clicking it approves. In one account's register, everything stays in date order.
- **Matching:** an imported transaction is joined to one you typed if the account and amount are the same and the dates are up to 5 days apart. Your payee, category, memo and date stay. Two imports become one transfer if the same amount left one account and arrived in another, up to 5 days apart, and neither has a category yet. This happens by itself only if each has just one possible match, and you haven't edited the one that would be taken in. Otherwise you choose. Transfers into or out of the budget need a category, so you enter those yourself, and the other side is then matched.
- **Matched** transactions say so while they wait for review. They can be separated at any time, which brings back both. The Source panel shows each bank's row.
- A whole import is one step to undo, until you quit. After that it can be imported again.
- After an import the account opens, and the new rows slide in and stay marked for a moment. With the Mac's Reduce Motion setting on, they are only marked.
- Editing an imported transaction shows what the bank said under each box whose saved value is different. This also covers one you typed that was matched.
- Payees are cleaned as they are imported: card reader and bank prefixes, store numbers and dates are removed, and text all in one case is capitalized. If you renamed earlier transactions with the same cleaned text, the name on the one with the latest date is used instead. Text that only names a kind of payment, such as a check or ATM withdrawal, never passes a name on, and checks keep their number. "Clean Up Imported Payees" in the File menu does the same for earlier imports you haven't renamed, as one step to undo.
- A Source column says Imported, or Manual for a transaction you typed. Clicking it opens a panel on the right with the file name, when it was imported, and every column of the bank's row as it was written. If a pending transaction has settled, both rows are shown. While the panel is open it follows the selected row.

### Categorization order

1. Your explicit rules, by payee, amount range or account.
2. What you chose before for the same payee.
3. The local model, only for payees the first two miss. It picks from your category list and is always marked as a suggestion.

If you recategorize the same payee twice, the app offers to make it a rule. Bulk and retroactive changes show a before-and-after preview, apply as one undoable step, and skip reconciled items unless you include them. Changing categories in months you have budgeted also changes those budgets, so the preview shows that too. Months before the budget starts affect only charts.

### Local model

Use Apple's on-device model through `SystemLanguageModel`. It needs macOS 26 and a Mac that supports Apple Intelligence. Without it, rules and history still work.

The same Apple framework now also reaches [Apple's cloud model and other server models](https://developer.apple.com/documentation/foundationmodels.md). The build must fail if code uses `PrivateCloudComputeLanguageModel` or any provider other than the on-device one.

The model reads only [4,000 to 8,000 tokens](https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models.md) at a time, so payees go in small batches.

### Plaid

| Fact | Effect on Budgie |
| --- | --- |
| Trial covers [10 connections, and removing one doesn't free its slot](https://support.plaid.com/hc/en-us/articles/39994173227159-What-is-the-Plaid-Trial-plan) | Banks beyond the cap stay on CSV. |
| Trial includes Transactions, Balance and Investments | Enough for this plan |
| Paid plans charge [monthly per connection](https://plaid.com/docs/account/billing/); prices appear only after you apply | Get the price before going past the trial |
| Bank login can run [without a server](https://plaid.com/docs/link/hosted-link/index.html.md) | No backend to host. The Mac flow needs a trial run first. |

Plaid's secret and access tokens live in the Mac's Keychain, never in the repo or the app bundle. This is safe only while you are the sole user. If you ever distribute Budgie, Plaid would need a server. Only the Mac talks to Plaid; the iPhone receives the results through iCloud.

## iCloud sync

Each device keeps its own database, and individual records sync through your private CloudKit database. The database file itself never goes into iCloud Drive.

### Database and sync library

The database is the SQLite built into macOS, used directly with no outside library. It builds inside Claude's sandbox, and SQLiteData doesn't, because it is a Swift package that uses macros. It also keeps outside code away from the data.

How to sync is decided in Phase 6. The storage follows the sync rules below from the start, so these stay possible:

| Option | For | Against |
| --- | --- | --- |
| [SQLiteData](https://github.com/pointfreeco/sqlite-data) | Sync included; encrypts synced fields | Outside dependencies; fixed conflict rule; won't build in the sandbox; may need its own table definitions |
| SwiftData | Built by Apple; least code | Less control over SQL and conflicts; won't build in the sandbox |
| Apple's CKSyncEngine directly | Most control | You write [storage, conflicts and account changes](https://developer.apple.com/tutorials/data/documentation/cloudkit/cksyncengine-5sie5.md) yourself |

### Keeping the ledger balanced

SQLiteData merges conflicts field by field, and the latest edit wins. Any sync should be assumed to work this way. That is dangerous for a ledger. If two devices edit different lines of one split, the merged lines may no longer sum to zero.

**All lines of a transaction are therefore stored and synced as one field.** Whichever version wins was balanced when it was saved. The searchable table of lines is rebuilt locally and never synced.

| Conflict | Result |
| --- | --- |
| Two devices change amounts in the same transaction | Latest edit wins; the other is kept in a local change log |
| One changes the memo, the other the split | Both kept |
| Two devices assign to the same category and month | Latest wins; Ready to Assign recalculates |
| Both devices import the same file | One copy, because both create the same record ID |
| Both create the same scheduled item | One copy, for the same reason |
| One deletes, the other edits | The transaction is kept and flagged; deletion is a reversible mark |

### Rules to follow from the first release

Sync comes in the last phase, but these are painful to add later:

- Every record has a globally unique ID, and no other column has a uniqueness rule. SQLiteData [requires this](https://github.com/pointfreeco/sqlite-data/blob/main/Sources/SQLiteData/Documentation.docc/Articles/CloudKitSync.md).
- Database changes only add tables or columns. They never rename or remove them.
- Balances and budget totals are always calculated, never synced.
- Record IDs are visible to Apple even when fields are encrypted. IDs built from bank data use a secret key, so amounts and payees can't be guessed from them. The key is kept in the encrypted ledger and goes wherever the ledger does.

### What Apple can see

With Advanced Data Protection on, encrypted CloudKit fields are [end-to-end encrypted](https://support.apple.com/102651). Without it, Apple holds keys that can decrypt them. If you care about Apple not being able to read this, turn it on and save the recovery key.

CloudKit [isn't available](https://developer.apple.com/help/account/reference/supported-capabilities-macos) to free developer accounts, so this phase needs the paid Apple Developer Program. If you reset your iCloud encryption keys, the cloud copy is lost and the app re-uploads from the Mac.

## Charts, theming and app structure

### Charts

| Chart | Shows | Rule |
| --- | --- | --- |
| Net worth | Assets, debts and net over time | Includes tracking accounts; market change shown separately from contributions |
| Spending by category | Stacked bars per month, $ or % | Excludes transfers; investing contributions can be switched on |
| Income by source | Stacked bars per month, $ or % | Excludes market change |
| Net | Income above zero and spending below it for each month, with a line for what was left | Counts the same as the two charts above |

Refunds reduce their category. If a category is net negative for a month, the $ view shows it below zero and the % view leaves it out with a note. Clicking a bar opens its transactions.

- Charts is in the sidebar, under All Transactions. The months shown are the last 12, this year, or all of them.
- Spending and Income stack the top-level categories. Choosing one in the list beside the chart shows what is inside it, with its own amounts as "Other". Choosing one with nothing inside lists its transactions.
- Spending counts whatever paid for it, tracking accounts too, so it can be more than the Budget screen shows. Money moved between the budget and tracking accounts, such as investing and paying off a loan, is left out of both charts. A checkbox adds it to Spending and Net.
- Uncategorized transactions have their own grey part in Spending. Uncategorized money coming in lowers it, and can take it below zero.
- A category with no color of its own gets a standard one that isn't used beside it, in this chart only. It stays the same when the months change.
- Net is green for income and red for spending, and the line is the text color. Nothing else in the app uses green and red this way. It has no % view. Pointing at a month shows all three amounts, and the line stops at the last month with anything in it.
- The transactions behind a bar are listed in All Transactions, under a label saying what they are. Clicking the label shows everything again.

With balances only, net worth is accurate only on dates you entered a balance. The chart marks those dates and holds the last value between them.

### Theming

All styling comes from one theme: base font size, navigation, header and ledger fonts, and core colors for light and dark. Screens can't set their own fonts or colors, and a build check enforces that.

- The starting font is Azeret Mono everywhere. It's a free font you install on the Mac. If it's missing, macOS's own monospaced font stands in. Colors are greys, with blue for money in and orange for money out.
- There are eight ready-made themes, each with light and dark colors: Grey (the starting one), High Contrast, and six based on popular editor themes: Catppuccin, Solarized, Gruvbox, Nord, Rosé Pine and Tokyo Night. Their colors are adjusted where needed, so text always has a contrast of at least 4.5.
- The Display tab in Settings chooses the theme, the text size, and light, dark or whatever the Mac uses. Rows, boxes and panels grow with the text. These choices are kept in the app's settings, not in the ledger.
- The sidebar and the strip behind the window's buttons are themed too. The sidebar reaches the window's edges, and can be resized or hidden.
- Category colors aren't part of a theme. The standard ones shift slightly to stand out in each theme, and your own hex colors stay exactly as you set them.
- The ledger font must have equal-width digits so columns line up.
- The Display tab lists the theme in use, then each of its colors as a light and a dark dot, then the fonts for the sidebar, the headings and controls, and the ledger. Clicking a dot picks a new color or takes a hex code. The whole app shows each change at once.
- Beside that list, a preview that stays in view shows a made-up register, with a switch above it for the light or dark colors. Opening a color shows its side.
- Ready-made themes never change. Changing a color or font in one makes your own copy, which can be renamed, duplicated and deleted.
- Your own colors are used exactly as they are. A warning marks text colors that are hard to read.
- A theme can be saved as a file and opened again. The file holds its name, colors, fonts and the text size. Opening one always adds a new theme.
- Theme files hold no financial data, so they can live in git.

### Code structure

- **Core:** ledger, budget math, import and rules, in plain Swift with no interface or Apple-only code. Tests run quickly, and in the cloud.
- **Storage and sync:** database, CloudKit.
- **Connections:** Plaid, the only module allowed to call outside services.
- **App:** SwiftUI screens for Mac, later iPhone.

Minimum version: macOS 26, which the on-device model needs.

## Phases

Each phase ends with something you can use and a check it must pass. Real data waits until Phase 1's checks pass on fake data.

| Phase | Delivers | Done when |
| --- | --- | --- |
| 0. Prove the risky parts | Claude settings on your Mac; two separate apps; the two reviewers; Plaid login on Mac using its test banks | Claude can't read a decoy file in Budgie's storage or Downloads; both reviewers reject planted problems |
| 1. Ledger | Accounts, splits, transfers, CSV import, payee cleanup, reconciliation, scheduled items, backups | Importing overlapping files adds no duplicates; a backup restores exactly; then one real statement reconciles to the cent |
| 2. Budget | Monthly assignments, cards, tracking accounts, past and future months | The worked month above matches; the balance check holds on random data |
| 3. Categorization | Rules, history, local model, bulk and retroactive changes | A bulk change can be fully undone; the build rejects cloud models |
| 4. Charts | The four charts | Chart totals equal ledger totals |
| 5. Plaid | Bank feeds next to CSV | A bank switched from CSV to Plaid creates no duplicates |
| 6. iCloud and iPhone | Sync, then the iPhone app | Two devices edited offline, including the same split, end up identical and balanced |

**Phase 6 needs the paid Apple Developer Program.** Delaying the fee means sync is proven late, so storage may need some rework then. Following the sync rules from Phase 1 keeps that risk down. Until then, real data lives only on the Mac and in your backups.

Phase 6 can move ahead of Plaid; neither depends on the other.

### Phase 1 order

Build in small steps, each its own pull request with tests:

1. Budgie and Budgie Dev app targets with separate app IDs and storage, the fake data generator, and the build review running on Release builds in Xcode.
2. Core ledger: accounts, categories, lines, the sum-to-zero rule, opening balances, transfers and splits.
3. Storage that follows the sync rules above, with daily backup, encrypted export and restore.
4. Screens, all styled from the theme file, in four parts:
   - 4a: the theme, account list and register.
   - 4b: adding and editing accounts and transactions.
   - 4c: categories: nesting, order, colors, their Settings page and the right-hand panel.
   - 4d: encrypted ledger and backups with a recovery code, a reminder to keep an encrypted export elsewhere, and a way to start over when there is nothing to restore.
5. CSV import, in three parts:
   - 5a: reading a bank's file, column mapping, duplicate removal, pending transactions, payee cleanup and the Source column.
   - 5b: the review queue, and matching with typed transactions and the other half of transfers.
   - 5c: category suggestions.
6. Reconciliation, then scheduled transactions.
7. Theming, moved up from Phase 4 and built before 5b, in two parts:
   - 7a: ready-made themes, light and dark, and text size.
   - 7b: editing colors and fonts, your own themes, and theme files.

Phase 2 comes next, before 5b, 5c and 6, in two parts:

- 2a: the budget math, and saving what is assigned.
- 2b: the Budget screen and Reset Budget.

Phase 4 was started after 5b, before 5c, 6 and Phase 3, in two parts:

- 4a: the Spending, Income and Net charts.
- 4b: the Net Worth chart.

### Left out

Windows, multiple currencies, shared budgets, category targets, investment holdings and returns, bill payment, and App Store release.
