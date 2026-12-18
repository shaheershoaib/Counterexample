# Counterexample

A menu bar companion for macOS 26 by **Shaheer Shoaib**. One question stays in view while you talk. Expand **Evidence** to check what led to it.

## On your next call

1. Open Counterexample. Click the speech bubble in the menu bar to open or hide it. After the first launch of a new version the panel stays closed at startup. Select **Open at login** in the three-dot menu if you want it available after signing in.
2. Join a call. The menu bar shows **Call** once a supported app has sustained two-way audio activity. Counterexample checks your calendar and looks for a matching project. If more than one event fits, choose one. Use **Project** to correct a match or turn automatic sources off for this meeting.
3. For live suggestions, get everyone's consent, click **Listen** and choose **Mac audio** for remote speakers or **Microphone** for the room. Click **Start listening**. The menu bar shows **Listening**. Mac audio includes other apps and excludes your microphone. Share just the demo window to keep questions private.
4. Check the suggested question and its evidence before using it. Pin the panel to bring it forward for new voice questions. **AI wording** offers an alternative when Apple Intelligence is available. Save or dismiss questions as you go.
5. Click **Stop** to stop listening. Right-click the speech bubble for quick controls, including stop, pause detection and quit. Hiding the panel leaves the session running. Copy saved questions before the next call, **End and clear**, or quitting.

**No audio needed.** Type a comment and press Return. Try "We always approve refunds automatically" in Discovery. Demo focuses on disputed details. Discovery explores exceptions. The practice call in the three-dot menu uses fictional camping reservations. **Replay transcript** steps through a pasted transcript one turn at a time. Start fresh to keep earlier context out of a replay.

## Detection and scope

The app samples Core Audio activity flags every three seconds. It checks supported Zoom, Teams, Webex, FaceTime, Slack and browser process families. A calendar event alone cannot start a meeting. Audio or video playback alongside unrelated microphone use can look like a call. Muted calls, individual browser helpers and unusual routing can be missed. **Check calendar** works manually.

Detected sessions stop listening and clear active sources on a confirmed app switch, sustained inactivity (about 12 seconds), or the scheduled end. If an event overruns, start listening again. Calls within the same app without a gap can look like one conversation. Always use **End and clear** between clients. Manual sessions remain under your control. Uncopied questions and recent turns are in memory only and can disappear when the next automatic session starts.

## What is read

- The signed-in GitHub CLI supplies up to 100 recently pushed repositories. The app uses their names for matching. It skips forks, archives and conflicting owners when selecting recent pull requests. Duplicate names across owners are excluded. Optional **Include local projects** reads selected project guides and Markdown notes from a folder you pick, for this run only.
- A detected call or manual check reads the current primary Google Calendar through the installed Codex CLI. A previously authorized local calendar can serve as a fallback. With no project match, the meeting title and filtered agenda can still help. A distinctive project name in a typed or spoken turn can also trigger a match.
- Matching can send a short project keyword to the signed-in search providers. Slack searches joined channels and excludes direct messages. Calendar looks for earlier related descriptions. Granola history requires an authorized connector with compatible results. You can still paste a Granola transcript. GitHub reads use the account already active in the CLI. Missing tools or permissions reduce coverage.
- The app uses a short-lived read-only Codex app-server thread for connector calls. It does not ask a remote model to reason about the meeting. The CLI and services have their own data and logging policies. The app requests on-device US English speech recognition and keeps questions and evidence in memory. It does not send transcripts as search queries, save recordings, send messages or write to project services. Clipboard copies live outside the session.

Questions use English phrase rules and up to three keyword-ranked excerpts. A match is a lead to investigate. Check dates and actual records. Individual notes and transcripts are limited to 1 MB. The engine indexes up to 12,000 source lines, each truncated to 640 characters. The latest 300 turns are available in the session.

## Troubleshooting

1. If no call appears, check the speech bubble for paused detection. Try **Check calendar** or type a turn.
2. If context is missing, inspect **Evidence** and **Project**. Check that the intended GitHub CLI and Codex accounts are signed in.
3. If no voice question appears, check **Transcript**, the audio source and macOS Speech Recognition, Microphone or System Audio Recording permissions.
4. If the wrong context appears, clear sources or end the session. Quit to stop all activity. Return to a prior local build if necessary.
5. Report the version, input and a fictional reproduction in the project. Keep meeting data out of reports.

## Development

Use Swift 6.2 and the macOS 26 SDK. Run `swift test` and `./build.sh`. The latter creates an ad hoc signed build in `dist/Counterexample.app`. The private pull request workflow runs both. Optional local checks use `CHECK_LOCAL_MODEL=1`, `CHECK_CONNECTIONS=1` and an authorized project keyword in `CHECK_PROJECT`. Never enable those in CI. Connection checks only report counts and availability.

| Pilot check | Status | Evidence or follow-up |
| --- | --- | --- |
| Failure alerts | DEFERRED | Stream problems appear in the window. Add a silent-input warning. |
| Runbook | PASS | Five recovery steps above. |
| Diagnostics | DEFERRED | Provider errors and availability are visible. Add diagnostics for dropped audio without recording content. |
| Rollback | PASS | Stop, pause, quit or replace the local app. No remote project writes. |
| Peak load | DEFERRED | The test suite exercises 12,000 matching lines. Validate a full call with consent. |
| Recurring correctness | DEFERRED | Pull requests run regression tests. Add a scheduled end-to-end check with synthetic audio. |
| Ownership | PASS | Shaheer Shoaib owns the personal build and project. |

Copyright (c) 2026 Shaheer Shoaib. Apache License 2.0. See [LICENSE](LICENSE).
