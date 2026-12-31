# Progress

Update this file in the same pull request as the work. The spec says what each step means.

- [x] Phase 0: decoy file test passes on the Mac
- [ ] Phase 0: Plaid login trial with its test banks (can wait until Phase 5)
- [x] Phase 1.1: two app targets, fake data generator, build review in Xcode
- [x] Phase 1.2: core ledger
- [x] Phase 1.3: storage, backup, export, restore
- [ ] Phase 1.4: accounts, register, transaction entry
- [ ] Phase 1.5: CSV import
- [ ] Phase 1.6: reconciliation, scheduled transactions

## Notes for the next session

- Both apps use local signing with no Apple account. Decide on signing before real data goes in, because macOS may not recognise a rebuilt app as the same one.
- The build review covers every build of Budgie, Debug included, which is stricter than the spec asks.
- Inside Claude's sandbox, Swift packages, macros such as `@State`, and `xcodebuild test` don't work. Core is an Xcode module there, and `Package.swift` exists only so GitHub can run the Core tests.
- Storage uses the SQLite built into macOS. The app holds the whole ledger in memory and saves each change before showing it.
- The table of lines for searching isn't built yet. Add it when a screen needs it.
- Only Budgie Dev may open and save files you pick. Give Budgie the same permission when it gets export and restore.
- For step 1.4: the plain CSV export with its warning, and the reminder to keep an encrypted export elsewhere.
- For step 1.4: if the ledger is missing and there is no backup or export to restore, the app has no way to start over. Add one that asks first and keeps the old files.
- To fix before real data goes in: restoring into an empty app doesn't make a backup until the next change or launch, and a backup dated in the future by a wrong clock stands in for the real one when that day arrives.
- Budgie doesn't link Core or Storage yet. It will once it has something to show.
- Merging accounts or categories isn't built yet. It needs storage first.
- Adding a transaction dated before a tracking account's last balance update shifts the balance after it. Step 1.6 should handle this along with stored statement balances.
- Both apps are left out of test builds on purpose. Xcode gives an app built for testing permission to read the whole disk.
- For Phase 2: a tracking account can pay for something in an ordinary spending category, such as interest on a loan. No budget cash moves, so the budget math must leave these out.
- For Phase 6: the spec keeps and flags a transaction that one device deletes while another edits it. Nothing flags that yet.
