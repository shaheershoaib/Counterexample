# Prepared explanations implementation plan

**Goal** Give a speaker a concrete follow-up instantly when a valid one is ready.

**Architecture** The existing Swift Live review owns optional prepared wording. Desk validates the exchange before consuming it. AI suggestions remain separate from recorded speech.

1. Exercise ModelReviewTests with short, absent and unsafe WHY lines. Extend the Live format for text providers and the on-device schema. Keep legacy two-line answers usable.
2. Reproduce incidental passage matches in InvestigationFlowTests with fictional notes. Filter before capping Live excerpts and use one contiguous label set in Desk.
3. Test the same sequence through Desk for typed and finalized audio. Check that the follow-up completes synchronously in under 100 ms with no second call. Test revocation, corrections, transitions and history.
4. Apply the relevance check to ReviewSearch.find for Live and assert an unrelated lookup cannot be cited.
5. Update both SwiftUI surfaces and the app version. Run swift test with synthetic speech, ./build.sh, the existing scale suite and a fictional signed-in exchange. Verify the local install and keep repository review separate.
