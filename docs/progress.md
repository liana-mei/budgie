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
- [ ] Phase 1.4d, second part: export reminder, starting over
- [ ] Phase 1.5: CSV import
- [ ] Phase 1.6: reconciliation, scheduled transactions

## Notes for the next session

- Both apps use local signing with no Apple account. Decide on signing before real data goes in, because macOS may not recognise a rebuilt app as the same one.
- The build review covers every build of Budgie, Debug included, which is stricter than the spec asks.
- Inside Claude's sandbox, Swift packages, macros such as `@State`, and `xcodebuild test` don't work. Core is an Xcode module there, and `Package.swift` exists only so GitHub can run the Core tests.
- Storage uses the SQLite built into macOS, only in memory. Each save encrypts the whole database and replaces `ledger.locked`, and the app shows a change only once it is saved.
- A save of 30,000 fake transactions spends most of its time compressing, so check that first if saving ever feels slow.
- The security chip can't be reached from Claude's sandbox or from tests, which use `FakeKeyKeeper`. After changing `SecurityChip.swift`, try it in Budgie Dev.
- `BudgieDevApp.folder()` removes the unencrypted made-up data that earlier builds saved. Delete that code in the second part of step 1.4d.
- Starting over should use the same way of setting old files aside as recovering from an export does when the key is lost.
- The table of lines for searching isn't built yet. Add it when a screen needs it.
- Only Budgie Dev may open and save files you pick. Give Budgie the same permission when it gets export and restore.
- For step 1.4d: the reminder to keep an encrypted export elsewhere.
- Plain CSV export is put off, with no step chosen for it yet.
- For step 1.4d: if the ledger is missing and there is no backup or export to restore, the app has no way to start over. Add one that asks first and keeps the old files.
- Azeret Mono isn't bundled with the app, because the scan refuses font files. The iPhone app will need it bundled.
- The register is built from its own rows, not a standard Mac table, so typing and tabbing stay under its control. Column widths are kept separately for each kind of register. Columns can be wider than the window, and then the register scrolls sideways. The list also runs under the sidebar, so test register layout beside one.
- Dates are shown and typed in the format chosen in Settings. Saved data and file names always use `yyyy-mm-dd`.
- `tools/check.sh` builds Budgie Dev and runs every test and check. Use it instead of writing another script.
- Categories are dragged with the app's own pointer tracking, not the Mac's drag and drop, so nothing from another app can land there. Points are measured from the visible part of the list, so scrolling while dragging keeps hold of the same one. It relies on every row having the same height.
- Archiving a category also archives everything inside it. Bringing one back also brings back what it is inside and what is inside it.
- Every category change can be undone except adding one, because categories are never deleted.
- For Phase 6: moving categories on two devices can put each inside the other, or leave one in use inside an archived one. The ledger refuses to load that today, so sync needs a repair.
- A tracking account's balance can't be updated for a date before its last recorded balance. Step 1.6 can allow it once stored balances are handled.
- Undoing a rename can leave two accounts with the same name, if the old name was given to a new account in between. Balances stay right.
- A row being typed is lost if the app quits before it is saved.
- The Screens folder is shared code, but only Budgie Dev uses it so far. Its `LedgerModel` does the saving, searching, restoring and exporting. The main window and Settings screen are still in BudgieDev. Budgie doesn't link Core or Storage yet. It will once it has something to show.
- Merging accounts or categories isn't built yet. It needs storage first.
- Adding a transaction dated before a tracking account's last balance update shifts the balance after it. Step 1.6 should handle this along with stored statement balances.
- Both apps are left out of test builds on purpose. Xcode gives an app built for testing permission to read the whole disk.
- For Phase 2: a tracking account can pay for something in an ordinary spending category, such as interest on a loan. No budget cash moves, so the budget math must leave these out.
- For Phase 6: the spec keeps and flags a transaction that one device deletes while another edits it. Nothing flags that yet.

## Known backup and export cases still open

All are rare or small. None deletes a backup.

Open:

- **An old key file can bring back an old recovery code. Fix before real data goes in.** If only `ledger.key` is restored from an older copy, the next save puts the older code back into the ledger, and the newest code stops opening it. The app still says a code is saved. The same may follow if saving a new code fails and putting the old key file back fails too. To fix it, store a number with each locked copy of the key, raise it with every new code, and always keep the highest. This changes the file format, so Budgie Dev has to start again.
- **A backup locked with a different key.** If someone copies one in under today's date, the app reports that it can't back up and leaves the file alone.
- **Backups folder can't be read.** The app warns that backing up failed and won't restore over the current data, but the list in Settings still says there are no backups.
- **Clock was ahead, app not used.** If nobody opens or changes anything between the clock being corrected and the misdated day arriving, that backup counts as the day's own and no new one is made. The date alone can't reveal this.
- **Clock was ahead, renaming fails.** If the misdated backup can't be renamed until its day arrives, the warning clears and that day is skipped.
- **Clock was behind.** Every daily backup dated after the wrong date is renamed as possibly misdated. They are kept forever and don't count towards the 30. Flying west across midnight can do this to one backup.
- **Backups folder copied without its file dates.** The list shows when the files were copied, not when they were made. The right day is still in each file name. Fix before real data goes in.
- **Two backups made in the same minute for the same reason** look the same in the list, because it doesn't show seconds.
- **VoiceOver** reads a backup's time on its Restore button, but not its reason.
- **Ledger names in export file names.** Handle blank or very long names, line breaks and a leading dot before ledgers can be named.
- **A few tests** use made-up dates in 2000, one of them to test a leap day. The spec says fake dates should be in 2001.
