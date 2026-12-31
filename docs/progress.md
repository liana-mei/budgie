# Progress

Update this file in the same pull request as the work. The spec says what each step means.

- [ ] Phase 0: decoy file test passes on the Mac
- [ ] Phase 0: Plaid login trial with its test banks (can wait until Phase 5)
- [x] Phase 1.1: two app targets, fake data generator, build review in Xcode
- [ ] Phase 1.2: core ledger
- [ ] Phase 1.3: storage, backup, export, restore
- [ ] Phase 1.4: accounts, register, transaction entry
- [ ] Phase 1.5: CSV import
- [ ] Phase 1.6: reconciliation, scheduled transactions

## Notes for the next session

- The decoy file test needs Budgie's storage to exist, so do it once Budgie has been opened for the first time.
- Both apps use local signing with no Apple account. Decide on signing before real data goes in, because macOS may not recognise a rebuilt app as the same one.
- The build review covers every build of Budgie, Debug included, which is stricter than the spec asks.
- Inside Claude's sandbox, Swift packages, macros such as `@State`, and `xcodebuild test` don't work. Step 1.1 avoids all three. Settle this before step 1.2, which wants Core as plain Swift with quick tests.
- Both apps are left out of test builds on purpose. Xcode gives an app built for testing permission to read the whole disk.
