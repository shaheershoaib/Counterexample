# Counterexample workspace implementation plan

Use SwiftUI and AppKit in the existing Swift package, with one session owner.

1. Test legacy records and citation lifetimes. Extend History, Coach, Recall and Desk to preserve turn-linked challenges in encrypted snapshots.
2. Test protected and missing selections. Add a registered hotkey, an AppKit Services handler and a manual fallback.
3. Test isolated Check state with synthetic evidence. Use existing bounded search with only known project keys. Cancel stale results.
4. Test recap and question classification. Replace HistoryView with a searchable meeting browser and sourced review.
5. Add CheckView. Integrate the workspace and detected-call prompt in App, Workspace and Companion. Test session preservation and idle state.
6. Run the full synthetic suite, sign, review changes, run Mac CI and exercise the installed app. Use no real meeting audio.
