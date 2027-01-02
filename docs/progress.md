# Progress

Update this file in the same pull request as the work. The spec says what each step means.

- [x] Phase 0: decoy file test passes on the Mac
- [ ] Phase 0: Plaid login trial with its test banks (can wait until Phase 5)
- [x] Phase 1.1: two app targets, fake data generator, build review in Xcode
- [x] Phase 1.2: core ledger
- [x] Phase 1.3: storage, backup, export, restore
- [x] Phase 1.4a: theme, account list, register
- [x] Phase 1.4b: adding and editing accounts and transactions
- [x] Phase 1.4c: categories: nesting, order, colors, Settings page
- [x] Phase 1.4d, first part: encrypted ledger and backups, recovery code
- [ ] Phase 1.4d, second part: export reminder, starting over (put off, see "For later")
- [x] Phase 1.5a: reading bank files, column mapping, duplicates, pending transactions, payee cleanup, Source column and panel, choosing columns
- [x] Phase 1.5b: reviewing imports, matching typed transactions and transfers
- [ ] Phase 1.5c: category suggestions
- [ ] Phase 1.6: reconciliation, scheduled transactions
- [x] Phase 1.7a: ready-made themes, light and dark, text size (built before 1.5b)
- [x] Phase 1.7b: editing colors and fonts, your own themes, theme files
- [x] Phase 2a: budget math, saving assigned amounts (built before 1.5b)
- [x] Phase 2b: Budget screen, Reset Budget in Settings
- [x] Phase 4a: Spending, Income and Net charts (built before 1.5c)
- [ ] Phase 4b: Net Worth chart, with market change in small bars under it

## Notes for the next session

- The build review covers every build of Budgie, Debug included, which is stricter than the spec asks.
- Inside Claude's sandbox, Swift packages, macros such as `@State`, and `xcodebuild test` don't work. Core is an Xcode module there, and `Package.swift` exists only so GitHub can run the Core tests.
- Storage uses the SQLite built into macOS, only in memory. Each save encrypts the whole database and replaces `ledger.locked`, and the app shows a change only once it is saved.
- A save of 30,000 fake transactions spends most of its time compressing, so check that first if saving ever feels slow.
- The security chip can't be reached from Claude's sandbox or from tests, which use `FakeKeyKeeper`. After changing `SecurityChip.swift`, try it in Budgie Dev.
- The table of lines for searching isn't built yet. Add it when a screen needs it.
- Only Budgie Dev may open and save files you pick. Give Budgie the same permission when it gets export and restore.
- Azeret Mono isn't bundled with the app, because the scan refuses font files. The iPhone app will need it bundled.
- The register is built from its own rows, not a standard Mac table, so typing and tabbing stay under its control. Column widths are kept separately for each kind of register. Columns can be wider than the window, and then the register scrolls sideways. Test register layout beside a sidebar.
- Dates are shown and typed in the format chosen in Settings. Saved data and file names always use `yyyy-mm-dd`.
- `tools/check.sh` builds Budgie Dev and runs every test and check. Use it instead of writing another script.
- Categories are dragged with the app's own pointer tracking, not the Mac's drag and drop, so nothing from another app can land there. Points are measured from the visible part of the list, so scrolling while dragging keeps hold of the same one. It relies on every row having the same height.
- Archiving a category also archives everything inside it. Bringing one back also brings back what it is inside and what is inside it.
- Every category change can be undone except adding one, because categories are never deleted.
- For Phase 6: moving categories on two devices can put each inside the other, or leave one in use inside an archived one. The ledger refuses to load that today, so sync needs a repair.
- A tracking account's balance can't be updated for a date before its last recorded balance. Step 1.6 can allow it once stored balances are handled.
- Undoing a rename can leave two accounts with the same name, if the old name was given to a new account in between. Balances stay right.
- A row being typed is lost if the app quits before it is saved.
- Themes are in `Screens/Themes.swift`. `madeReadable()` strengthens any color that is too faint, so the colors on screen can differ slightly from the ones written there. Sizes that hold text go through `theme.scaled`.
- Your own themes are in `Screens/OwnThemes.swift`, and `ThemeEditor` is the only thing that saves them. The list of fonts is only put together when its dropdown is opened.
- Hover notes are small windows the app places itself. The Mac's popover opened far from the icon.
- `Ledger.budget(through:)` in `Core/Budget.swift` works out every month from the start of the budget. Nothing it returns is saved. Only the assigned amounts and the first month are.
- The store starts the budget with the first change it saves. A ledger from before version 6 of the database starts in the month of its next change, so until then it has no budget to show.
- Resetting the budget sets amounts to zero instead of removing them, because saving never removes a record.
- Uncategorized money coming in stays in the Uncategorized row, where it can hide uncategorized spending. A note on that row says so.
- `BudgetSheet` works out what the Budget screen lists, and `BudgetEditor` handles its months and typing. Only the row being typed in is drawn again, because twelve months of many categories is slow to draw.
- A refund on one card, with unfunded spending on another, can show a negative amount set aside for the first card.
- Budgie Dev's made-up data ends today, or on the 15th if today is earlier, so some of it can be dated ahead. Start Over in the Saves tab of its Settings replaces an older fake ledger, after backing it up. Tests keep using 2001.
- The search box is the app's own, because the Mac's built-in one always keeps a wide gap between itself and the buttons beside it.
- `Ledger.chartTotals` in `Core/Charts.swift` decides what each chart counts. Income less spending equals the change in net worth, apart from opening balances and market change. A test checks that.
- `ChartSheet` works out where each block of a bar starts and ends, so clicks and drawing use the same numbers. Swift Charts only draws them.
- For later: revisit the chart colors. Categories without a color take unused standard ones in list order, which starts with two blues, a teal and a green, so they look alike. One idea is an order where neighbors contrast, checked for color blindness. Another is shades of the parent's color inside a category. Colors you chose should stay.
- For later: moving money from one category to another in one step.
- The sidebar is laid out by `SidebarLayout`, not the Mac's split view, which floats it in a panel with a gap around it. The register no longer runs under it in the app, but one of its tests still covers that.
- The sidebar's list has its own highlight turned off, so the theme's shows instead.
- The Screens folder is shared code, but only Budgie Dev uses it so far. Its `LedgerModel` does the saving, searching, restoring and exporting. The main window and Settings screen are still in BudgieDev. Budgie doesn't link Core or Storage yet. It will once it has something to show.
- To try importing, save the made-up bank files from the Saves tab in Budgie Dev's Settings, then import them in order.
- Whether a transaction is pending, and when it was imported, comes from its bank rows. Neither is stored with the transaction itself.
- Each bank row keeps the name the import gave its payee. If the transaction has a different one, you renamed it, and later imports learn from that.
- File names have been kept since version 5 of the database. Earlier imports say the name wasn't recorded.
- Payee cleanup works from a fixed list of prefixes in `Core/PayeeNames.swift`. It leaves cities and states in the name, and capitalizes names such as McFake as Mcfake.
- Matching is in `Core/Review.swift`. Each bank row has its own review mark, and remembers which transaction it came from if that was joined to another. The one that was taken in is only marked as deleted, so separating brings it back exactly.
- Everything imported before version 7 of the database counts as not reviewed. Matches among those are offered, never made automatically. Only a new import joins anything by itself.
- A pending transaction isn't matched with one you typed until it settles, so both show until then. Only the typed one counts.
- A pending transaction the bank dropped stays until you delete it.
- Separating leaves anything that was carried over: a memo, and for a pending transaction also the payee and category.
- For later: the Source column could show a checkbox for each place a transaction came from (manual, import, and bank sync once it exists), so what was confirmed twice stands out. How it looks isn't decided.
- To see a transfer matched and a tip to match by hand, import all six of the made-up bank files in order.
- Files with one amount column and a separate column that says debit or credit can't be read correctly yet. Every amount looks like money in.
- Choosing a different account in the import window guesses the columns again, so corrections made before that are lost.
- For Phase 6: two devices that each import before their first sync make different secret keys, so the same row gets two IDs. One key has to win, and the other device's rows need new IDs.
- Merging accounts or categories isn't built yet. It needs storage first.
- Adding a transaction dated before a tracking account's last balance update shifts the balance after it. Step 1.6 should handle this along with stored statement balances.
- Both apps are left out of test builds on purpose. Xcode gives an app built for testing permission to read the whole disk.
- For Phase 6: the spec keeps and flags a transaction that one device deletes while another edits it. Nothing flags that yet.
- A few tests use made-up dates in 2000, one of them to test a leap day. The spec says fake dates should be in 2001.

## For later: saving, backups and exports

Put off on 2027-01-01 to work on other parts first. Nothing here blocks step 1.5.

### Before real data goes in

- **Signing.** Both apps use local signing with no Apple account. Decide on signing before real data goes in, because macOS may not recognise a rebuilt app as the same one. A signed app could also keep its key in the Keychain, which checks which app is asking. The security chip doesn't.
- **An old key file can bring back an old recovery code.** If only `ledger.key` is restored from an older copy, the next save puts the older code back into the ledger, and the newest code stops opening it. The app still says a code is saved. The same may follow if saving a new code fails and putting the old key file back fails too. To fix it, store a number with each locked copy of the key, raise it with every new code, and always keep the highest. This changes the file format, so Budgie Dev's made-up data has to be cleared and made again.
- **Starting over.** If the ledger can't be opened and there is no backup, code or export, the app has no way to start again. Add a button to that screen only. It asks first, sets the old files aside the way recovering from an export does when the key is lost, and makes a new key and recovery code. Budgie Dev gets new made-up data.
- **Export reminder.** A quiet line above Settings in the sidebar when there has been no encrypted export for 30 days and something has changed since the last one. Clicking it opens Saves, which also shows the date of the last export.
- **Backups folder copied without its file dates.** The list shows when the files were copied, not when they were made. The right day is still in each file name.

### Features

- **Plain CSV export,** with a warning that anyone can read the file and that it can't be restored. One row for each category in a split, and one for each account in a transfer. Columns are Date, Account, Payee, Category, Memo and Amount. Names that start with a symbol such as `=` must be made safe for spreadsheets.
- **Fewer backups on the iPhone,** perhaps 5, because each one is a full copy.

### Small or rare cases

None of these deletes a backup.

- **A backup that can't be given the first recovery code** isn't tried again. The message says it still opens on this Mac, which isn't true if it is damaged.
- **A backup locked with a different key.** If someone copies one in under today's date, the app reports that it can't back up and leaves the file alone.
- **Backups folder can't be read.** The app warns that backing up failed and won't restore over the current data, but the list in Settings still says there are no backups.
- **Clock was ahead, app not used.** If nobody opens or changes anything between the clock being corrected and the misdated day arriving, that backup counts as the day's own and no new one is made. The date alone can't reveal this.
- **Clock was ahead, renaming fails.** If the misdated backup can't be renamed until its day arrives, the warning clears and that day is skipped.
- **Clock was behind.** Every daily backup dated after the wrong date is renamed as possibly misdated. They are kept forever and don't count towards the 30. Flying west across midnight can do this to one backup.
- **Two backups made in the same minute for the same reason** look the same in the list, because it doesn't show seconds.
- **VoiceOver** reads a backup's time on its Restore button, but not its reason.
- **Ledger names in export file names.** Handle blank or very long names, line breaks and a leading dot before ledgers can be named.

## Ideas not decided yet

- **Open source:** choose a license, and write short pages on privacy, reporting security problems and contributing with fake data only.
