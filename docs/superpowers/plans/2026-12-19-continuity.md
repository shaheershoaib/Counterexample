# Meeting continuity implementation plan

Use Swift, SwiftUI and XCTest. Keep the archive independent from the transient 300-turn window. Use only synthetic test data.

- [x] Test concurrent input, teardown and speaker separation. Implement independent audio analysis in Listening and integrate the picker.
- [x] Test a store restart and deletion. Add protected local records and exact project matching.
- [x] Test attribution, commitments and reassessment in Meeting. Implement role-aware suggestions and history-based questions.
- [x] Add searchable history, retention controls and meeting lifecycle updates to Desk. Test transitions, corrections, privacy and recall in a second meeting.
- [x] Test two returning remote voices in a single stream. Bundle a local diarizer and add meeting-specific naming and correction.
- [x] Build the signed release, run the tests, check the menu bar app and verify the private pull request.
