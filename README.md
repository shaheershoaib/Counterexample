# Counterexample

A menu bar companion for macOS 26 by **Shaheer Shoaib**. One question or talking point stays in view while you talk. Expand **Evidence** to check what led to it.

## Live, Check and Memory

Use **Live** during a call, **Check** for a claim you find anywhere, and **Memory** to revisit a meeting. Switching tabs leaves the current session alone. A listening indicator and Stop control stay visible while using Check or Memory.

### Check selected text

Highlight text in an app and press **Control + Option + Command + C** while Counterexample is running. The shortcut needs Accessibility permission for Counterexample. Open the settings from Check. You can also use **Services → Check with Counterexample** in apps that offer it, or paste into Check and press **Command + Return**. The app only requests a selection on demand. It skips protected fields, never monitors the clipboard and cannot read images. Choose up to 16 KB of text.

Select **Investigate** to get a judgment and, where useful, one question. Check uses the provider and model in **AI settings**. The line below Investigate shows the selection. If a key or model ID is missing, **Set up AI** opens settings. Apple Intelligence runs on this Mac. A unique project match can bring in earlier meetings and connected sources. Meeting and project searches use a known project keyword. Outside deployment checks, multiple plausible projects appear as choices so their private histories stay separate. Archived projects missing from the current catalog and repositories with duplicate names require explicit selection. Select a project to disambiguate, or choose **Text only** to disable lookups for subsequent checks until you change it or quit. A manually selected project applies to the current check. **Clear** removes the selection and results. Check does not save to Memory or add to Live.

### Review with AI

**OpenAI (Codex sign-in)** is the default for explicit investigations. Install Codex in Applications and sign in with ChatGPT. This uses the account's model access and limits. No provider key is needed. **View requests** shows what went out. If a review fails the error stays visible. For an editable one-time request use **Review with AI**. For on-device review, choose **Apple Intelligence**. Live and Check need a working AI provider to suggest an intervention.

When **Live** is enabled with Codex, the app can start one local Codex process before your first turn, or two with automatic search. This step sends no meeting content. It keeps up to two idle processes for that meeting. Each review uses a fresh, temporary, read-only thread with tools disabled. If setup fails before any prompt is sent, Live can use the single-request runner. Pausing Live or ending the meeting closes the workers. Check and other providers keep their own request paths.

Under **AI settings**, connect a trusted parent folder using **Repository evidence**. The app remembers the folder. It considers up to twelve direct GitHub clones and up to 512 recent non-merge commits per local origin default branch, without fetching. A named contributor's UI work can surface even when the claim omits the project. When contributor lookup has no result, at least two distinctive terms from the claim can identify a matching source path changed in the last 64 non-merge commits. The app shows a possible match only when one repository scores highest. A match by topic cannot identify the person who made the edit. Explicit phrases such as “on their end” and “their own system” keep the review on the conversation alone. These are language cues and can miss an indirect reference. Choose **Use conversation only** to exclude connected projects and earlier attachments in Live. Newly added notes become available for later turns. A shared project name narrows Git lookups to matching repositories without linking their meeting histories. When a Live turn compares projects and no project is pinned, Counterexample can search the named repositories together. It withholds ambiguous matches and keeps meeting histories separate. Check still requires an unambiguous project. Relevant snapshots can include sibling projects with the same project prefix, even across organizations in that folder. Initial requests can include author first names, paths, commit IDs, dates and compact observations about API routes, tests and workflows. Live compares up to two matching edits. It can describe changes to controls, reused lists and a limited set of fields read by a screen or returned by a service. For supported screen queries it can follow the imported client to a read and describe sample data and grouped totals. This is static evidence. A service the screen uses might have been built earlier, and a surrounding merge can contain work by other people. No raw patches are sent. A first-name match cannot establish identity, a workflow file cannot prove it ran, and local refs can be stale. Inspect **sources** before relying on the result. Disconnect the folder or choose **Text only** in Check to exclude this evidence. The editable one-time review does not inspect Git history.

Open **AI settings** with the gear in the header, Command-comma or the right-click menu. For a direct API connection, select **OpenAI (API key)** or **Anthropic (Claude API key)**. Enter a provider API key in the secure field, and keep or edit the model ID. These are direct [OpenAI Responses](https://developers.openai.com/api/docs/quickstart) and [Anthropic Messages](https://platform.claude.com/docs/en/api/messages/create) requests. The model must support that provider's text API. Billing and access depend on your API account. The app keeps each key in memory for this run. Use **Forget key** or quit to clear it. It never reads a key from another app.

In **AI settings**, choose **Use [provider] automatically in new meetings** once to review typed and spoken turns with that provider. The Mac remembers this choice separately for each provider. Recording still requires starting Listen. With automatic review off, enable **Use [provider] for this meeting** for new claims and replies. **Review latest** also enables the selected provider for this meeting and reviews the last turn. The current meeting grant resets at the end of the meeting or when switching projects. **Pause AI** clears temporary reviews for the current session and leaves the choice for future meetings intact. Selecting text alone never starts a cloud review. Check sends on explicit investigation. Changing the provider, credentials, model or search mode cancels pending requests and turns off Live sharing. The next explicit Check uses the new selection. A review can send the claim, recent context, matched excerpts and deployment or repository facts. A reply includes the original claim and up to five entries including the first clarification, the point you raised and the latest reply. Only share material you have permission to send. The Mac remembers the search mode.

- **Automatic** is the default. Live can search for a concrete example while the first answer is being written. The model can also request a missing fact when the extra search is available. It may send one follow-up to the same model with the original request and up to three matching lines, including labels and line numbers. A cloud review can use two billable requests. Editing the first request switches this review to preview first.
- **Preview first** opens an editable request in Check. You decide when to send the initial request and any follow-up. Automatic Live advice is off in this mode.
- **Off** skips the extra search. The initial request can still contain related excerpts. **Text only** in Check also disables project lookup. A cloud review still sends the visible text if you start one.

Use **View requests** to inspect request text during the review. No automatic retries. The model can request keywords only. Live searches active reference files and loaded project material. Check searches the matched project documents or matching deployment facts, excluding other deployments and unrelated history. Search inspects up to 28 loaded sources, the first 12,000 characters and 600 lines per source and the start of each line. Some sensitive patterns are filtered, but confidential information may remain. For confidential code, use Apple Intelligence or preview first. The model cannot open arbitrary paths, run commands, issue database queries or call connectors. Missing matches cannot establish that a feature or dependency is absent.

An assessment is a suggestion. Check it against the sources. The app screens for new numeric figures but cannot validate every inference. Automatic assessments and manual review text stay out of Memory. Any question you actually say or type can still appear in saved transcripts. Close the popover to discard the result. Cancel stops waiting and cannot recall an already submitted request.

### Investigate a deployment

In Live, select **Investigate in Check** on a question to inspect the triggering statement without ending the meeting. Try "Move the frontends and backends from Vercel and Railway to Cloudflare." Check uses the signed-in Railway and Vercel CLIs for read-only inventory. It lists projects and inspects accessible Railway environments, deployment status, service names and attached volume indicators. For Vercel it checks visible teams and projects for a listed production URL. A provider name narrows the search to that provider. Hosting and deployment terms without a provider can search both. **Text only** skips all inventory reads.

For a move, Check looks for a specific reason to challenge the plan, such as reliance on the old database after switching traffic. It distinguishes **No material objection** from **Not enough evidence**. Apple Intelligence can prioritize one test on this Mac. A reported rehearsal is a statement from the speaker. Counterexample never runs a cutover or verifies the result itself.

Project and service names narrow the results. With no clear name, Check prioritizes project families seen on both providers. You can expand the remaining entries. Inspect the team, environment and linked dashboard before relying on a match. A shared prefix does not establish a relationship. Check cannot establish a person's intent, which domains receive traffic, whether a database is used, or whether the destination supports a workload. It never moves resources or sends your selection to a hosting provider.

Each run reads at most 100 Railway projects and six environments, plus three Vercel teams and six pages. Calls time out after five seconds within a fourteen-second budget. Partial or unavailable means some scopes were skipped or could not be read. Verify the account in the CLI, then run Check again. Click **Clear** to cancel. No credentials, logs, environment variable values or source code are requested from hosting providers.

### Join or rejoin a meeting

Keep Counterexample running with call detection on. About two minutes before a scheduled meeting, a quiet reminder appears for up to 15 seconds. It shows the start time without the meeting title or link. Choose the available action or dismiss it. Meetings starting together share a reminder. This is a window from Counterexample that leaves your work in focus. It needs no macOS notification permission and stays out of Notification Center.

The menu bar shows the next meeting name and time remaining, for example **Design review · 3h 12m**. The name is visible when sharing your whole screen. Hover for the full title and start time. Click the name for **Join** or **Rejoin** on any meeting with a supported link in the next 24 hours, even before the reminder. Click the icon to show or hide Counterexample. Right-click either part for all controls, including when **Call** or **Listening** takes priority.

You can also join from **Live**, **Check** or **Memory**. Use the calendar button to choose between overlapping events or refresh the list. Opening a meeting link leaves your current tab and draft alone. Listening still requires a separate choice.

When there is no supported video link, **Open invite** takes you to the original Google Calendar event if its address is available. It leaves call detection, listening and your current meeting unchanged. If neither address is available, the meeting still appears in the schedule.

If you open another link during a call, the countdown stays beside **Call** or **Listening**. The link alone does not end the current session. On a newly detected call, Counterexample only matches the meeting you opened if it is currently scheduled. Use **Check calendar** once an early meeting starts. If both calls use the same app without a gap, end the first meeting before switching clients.

Arriving late or returning after leaving? **Join** stays available through the meeting and for 15 minutes after its scheduled end, provided the latest calendar still lists a supported link. **Rejoin** means this run of Counterexample already opened the link or matched a detected call to that meeting. Dismissing a reminder leaves the link available. **Pause call detection** clears the agenda and stops reminders until you resume.

### On your next call

1. Open Counterexample. Click the speech bubble in the menu bar to open or hide it. After the first launch of a new version the panel stays closed at startup. Select **Open at login** in the three-dot menu if you want it available after signing in.
2. Join a call. The menu bar shows **Call** when it detects a call. In a typed meeting, **Keep typing** dismisses the offer for that call. Ignoring it leaves the draft alone. **Switch to live** asks for confirmation before clearing unsaved text and opening listening controls. Counterexample checks your calendar and looks for a matching project. If more than one event fits, choose one. Use **Project** to correct a match or turn automatic sources off for this meeting.
3. Get everyone's consent. Choose **Listen**, leave **Both** selected, then **Start listening**. Your mic is **You**. Other voices come from Mac audio, including other apps. Wear headphones to prevent echo. Choose **Mac audio** for remote audio alone or **Microphone** to separate voices in the room. Share just your demo window.
4. Check the suggested question and its evidence before using it. Pin the panel to bring it forward for new voice questions. If AI is off, you can keep taking notes. The app does not fill in a question when a response fails.
5. Click **Stop** to stop listening. Right-click the speech bubble for quick controls, including stop, pause detection and quit. Hiding the panel leaves the session running. Choose **End meeting** between clients. Open **Memory** to search or delete saved meetings.

For live AI coaching, enable automatic review or turn on **Use [provider] for this meeting**. **Say this** or **Ask this** gives you a line to use directly, with the reason underneath. Say or type the line, or click **Said** or **Asked** if you paraphrased it. Add the reply as another turn. Live checks it against the original claim and can stay quiet when the concern is settled. **Dismiss** and **New topic** clear the thread. A topic change or a long delay can end it too.

**Earlier in this meeting** quotes a related recent statement while the model works. It is a reminder of what was said. It does not verify the claim.

With **Automatic** search, watch **Matching source** while Live is thinking. If the example is ready first, it becomes **Say this** with a cited reason. If a useful answer arrives first, a distinct **Example from sources** can appear below it. An answer that fails its citation checks cannot displace a valid one. Live may check another matching passage or follow a Git edit into the larger change that included it. New evidence can trigger the second request to the same model while the first is running. Both can incur usage even if the model ultimately stays quiet. Use **View requests** to inspect them or set search to **Off** to skip the extra step. A new turn cancels unfinished work. Scroll up in a typed session to revisit the answers already shown.

For a matching screen, **Matching source** can show the screen name and observed edit while you wait. When the source supplies an exact action phrase, a spoken line citing that edit must keep the phrase. This can withhold a valid paraphrase.

When a cited edit has a clear screen name, open **Show change** under the reply. It shows the navigation path when available, what changed, which information was already present and where to check the file and revision. You can do this on an earlier typed reply too. These details come from the local snapshot. They cannot prove which work someone timed or what the deployed app does. The control stays hidden for unclear matches, and withdrawing the source clears the details.

**If they ask why** expands a concrete example that the selected AI prepared with the current suggestion. When the very next turn asks just for an explanation, Live can show the prepared wording immediately with the original evidence, even after **Asked** or **Said**. This uses the previous snapshot. It does not check for changes on disk. A correction, changed context or missing example gets a fresh review. The first suggestion still waits for the model. The example is optional and never enters the transcript automatically.

Live filters incidental matches before choosing excerpts for automatic review, including when the model asks for a keyword search. A matching name alone is weak evidence. Check the linked source to confirm attribution.

Live gives the selected model recent speaker turns and asks it to identify the decision, what the evidence establishes, and the most consequential remaining assumption. A short follow-up such as “Why?” can refer to the previous suggestion without marking it as spoken. Live looks up the original claim again, treats the earlier suggestion as unconfirmed, and suppresses an identical line. A correction or complete answer can settle the issue. In a comparison, a project name is a clue only. Changed files and nearby routes cannot establish how long work took or prove a backend change is necessary.

When you enable Live with a Git folder connected, Counterexample checks folder access locally. macOS may ask for permission. If access is still pending when you speak, Live can answer from the available context. Use **Retry** once access is available to review the latest turn again. Granting access alone never resends a claim.

While the model is working, **Matching source** shows a detail from the sources for this turn. Expand Evidence to inspect the full entry. The model can put a specific supporting example in **Say this**. With no supporting evidence, it should keep examples conditional. A related path alone does not establish who changed it.

While authorized, Live prepares a temporary index of recent local Git authors and paths in memory. It checks the current revision before reuse. The extra search can examine a related new handler from the same commit or a containing merge, including declared actions, permissions and simulated storage. It can compare the exact route path in a related repository. A merge can include other contributors. A missing path cannot rule out another implementation or prove that a server change is required.

Live allows up to 1.4 seconds for local Git evidence. A partial search can include UI edits only after the author and repository checks finish. A matching name or a commit date cannot prove which edits the speaker meant or how long they took. If research is incomplete, Live labels the gap. Use **Check** to investigate further. Automatic mode allows at most one additional request per review.

**No audio needed.** Select **Start a typed meeting** in Live or **Type** during a call, enter what someone said and press Return. Scroll up to see earlier statements paired with each model response. Open **Evidence** under a response for the excerpts and Git records available for that turn. The conversation stays above the entry field. These reviews are temporary, even with Memory on. Turning AI off, changing the provider or project, withdrawing evidence or ending the session clears the responses. The practice call in the three-dot menu uses fictional camping reservations. **Replay transcript** steps through a pasted transcript one turn at a time with an explicit **Review with AI** action. Replays keep manual references but exclude meeting history and connected evidence.

## Speakers and Memory

Browse meetings by date in the list or enter a name, phrase, question or excerpt. **Review** puts the challenged statement, assumption, suggested question and related evidence together. Select the statement to jump to its line in **Transcript**. Spoken lines with a question mark appear separately from suggestions. Punctuation can miss questions. Decision and follow-up sections use simple English phrase matches, so check the quote before treating it as a commitment. Earlier versions have transcripts and suggestions but lack the original challenge links.

New saved meetings can include up to three short evidence excerpts per challenge. A citation to another meeting is a reference. Deleting or moving that earlier meeting out of the project hides its quote. A saved source excerpt reflects what was available at the time and can become outdated.

- **Transcript** shows who spoke. Click **Speaker 1** to enter a name, confirm a suggested introduction, clear a name, or change just that line. Changes work in **Memory** too. Names apply to one meeting. Stopping and restarting audio starts a new set of estimates. Short replies, fast handoffs, overlap, echo and background audio can cause missing or incorrect labels. Verify before attributing a decision.
- Saving in Memory starts on for each new meeting. Turn it off before speaking or typing for an unsaved session. Saved meetings include typed comments, transcript text, speaker labels, the meeting title, project, questions and bookmarks. The live view holds 300 turns. Memory keeps saved text beyond that window, up to 4,000 characters per turn. Practice and replay sessions stay out of history. No recordings or voice profiles are saved.
- Each saved meeting is encrypted with AES-GCM under the current user's Application Support/Counterexample/History directory. The key is in the local Keychain. Replacing an ad hoc signed build may prompt for Keychain access. An inaccessible key prevents opening history. There is no cloud recovery. Delete removes the local meeting file. It cannot remove copies from backups or the clipboard. Deleting an active meeting stops saving it. End it to clear live text.
- Internal meetings, client demos and discovery calls can share evidence through a matching project. **Project > Set a local project** links calls without needing a repository. Use a distinct project name. Correct a past meeting from **Memory**. An ambiguous project stem does not link history. **Clear sources** withdraws active evidence. Unlink a saved meeting separately in Memory.
- The app looks for decision phrases and open issues in up to 30 earlier meetings for the same project, retaining up to 400 candidate excerpts. It compares topic words, weekdays and numbers. Inspect the date, speaker and original quote in **Evidence**. These are prompts to check a possible change, not an authoritative record.

## Detection and scope

The app samples Core Audio activity flags every three seconds. It checks supported Zoom, Teams, Webex, FaceTime, Slack and browser process families. Dedicated Zoom meeting helpers can also signal a muted call. Other regular apps can trigger detection when one process uses both input and output. A calendar event alone cannot start a meeting. Audio or video playback alongside unrelated microphone use can look like a call. Muted calls, individual browser helpers and unusual routing can be missed. **Check calendar** works manually.

Detected sessions stop listening and clear active sources on a confirmed app switch, sustained inactivity (about 12 seconds), or the scheduled end. If an event overruns, start listening again. Calls within the same app without a gap can look like one conversation. Always use **End meeting** between clients. Manual sessions remain under your control. Unsaved sessions disappear when a new session starts.

## What is read

- The signed-in GitHub CLI supplies up to 100 recently pushed repositories. The app uses their names for matching. It skips forks, archives and conflicting owners when selecting recent pull requests. Duplicate names across owners are excluded. Optional **Include local projects** reads selected project guides and Markdown notes from a folder you pick, for this run only.
- While detection is on, Live reads the past 15 minutes and the next 24 hours from the primary Google Calendar via the installed Codex CLI every five minutes. The calendar button shows the same agenda from any tab and offers a refresh. The app can fall back to a previously authorized local calendar. Private Google events and generic busy placeholders are excluded. Local calendars may expose titled private meetings. Only a current event can supply meeting context. **Join** opens a recognized HTTPS link for Zoom, Google Meet, Teams, Slack or Webex when clicked. No automatic joining or recording. With no project match, the meeting title and filtered agenda can still help. A distinctive project name in a typed or spoken turn can also trigger a match.
- Matching can send a short project keyword to the signed-in search providers. Slack searches joined channels and excludes direct messages. Calendar looks for earlier related descriptions. Granola history requires an authorized connector with compatible results. You can still paste a Granola transcript. GitHub reads use the account already active in the CLI. Missing tools or permissions reduce coverage.
- The app uses a short-lived read-only Codex app-server thread for connector calls. These connector calls are separate from explicit cloud reviews. The CLI and services have their own data and logging policies. The app requests on-device US English speech recognition and keeps full source documents in memory. It does not send transcripts as search queries, save recordings, send messages or write to project services. Clipboard copies live outside the session.

Local suggestions and practice calls use English phrase rules and up to three keyword-ranked excerpts. A match is a lead to investigate. Check dates and actual records. Individual notes and transcripts are limited to 1 MB. The engine indexes up to 12,000 source lines, each truncated to 640 characters. The latest 300 turns are available in the session.

## Troubleshooting

If a Codex review fails or times out, open **View requests** to check what was attempted. Check sign-in and model availability in the installed Codex app. If sources are missing, check the connected folder and local origin refs. Cancel and disconnect the folder or turn off cloud advice to stop further requests. Report the time and error to Shaheer in the project using a fictional claim. Check model availability, the model ID, account access and the network before trying again. Never put an API key into a prompt or diagnostic report. Close the panel or quit if necessary. Report only a fictional reproduction.

If the shortcut fails, check the keyboard button in Check. Verify Accessibility access, try Services or paste instead. Reopen Counterexample after changing permissions. Use **Text only** for unexpected project matches. Quit to unregister the shortcut. Report persistent failures to the personal project using a fictional example.

1. If no reminder appears, check for paused detection and refresh the calendar. Reminders appear once per meeting while the app runs and only before the start. If you missed one, look under the calendar button. A meeting needs a recognized link for **Join**. If no call appears, try **Check calendar** or type a turn.
2. If context is missing, inspect **Evidence** and **Project**. Check that the intended GitHub CLI and Codex accounts are signed in.
3. If no voice question appears, check **Transcript**, the audio source and macOS Speech Recognition, Microphone or System Audio Recording permissions.
4. If the wrong context appears, clear sources or end the session. Quit to stop all activity. Return to a prior local build if necessary.
5. Report the version, input and a fictional reproduction in the project. Keep meeting data out of reports.

## Development

Use Swift 6.2 and the macOS 26 SDK. Run `swift test` and `./build.sh`. SwiftPM pins [FluidAudio](https://github.com/FluidInference/FluidAudio) with the diarizer trait. The build script checks the pinned [LS-EEND Core ML](https://huggingface.co/FluidInference/ls-eend-coreml) files against SHA-256 and bundles the model with both license notices. No speaker model download happens during a meeting. The script produces an ad hoc signed app in `dist/Counterexample.app`. The private pull request workflow runs both. To exercise both lanes and returning remote speakers on a Mac with the US English speech model installed, run these synthetic fixtures after building.

```sh
folder=$(mktemp -d)
say -v Samantha -o "$folder/one.aiff" 'We promised to deliver the new report on Friday.'
say -v Daniel -o "$folder/two.aiff" 'The customer is asking us to change the deadline to Monday.'
say -v Samantha -o "$folder/three.aiff" 'Please check if the billing address is still missing on the order.'
SYNTHETIC_VOICES="$folder" swift test --filter ListeningTests
```

Optional local checks use `CHECK_LOCAL_MODEL=1`, `CHECK_CONNECTIONS=1` and an authorized project keyword in `CHECK_PROJECT`. Use `CHECK_CONNECTIONS=1 swift test --filter Deployment` to test live inventory with both CLIs signed in. Never enable those in CI. Connection checks only report counts and availability.

| Pilot check | Status | Evidence or follow-up |
| --- | --- | --- |
| Failure alerts | DEFERRED | Review, shortcut, stream and archive failures appear in the window. Add a silent-input warning. |
| Runbook | PASS | Five recovery steps above. |
| Diagnostics | DEFERRED | Provider errors and availability are visible. Review timing is logged without prompts. Add end-to-end correlation for lookup failures and dropped audio. |
| Rollback | PASS | Cancel, choose Apple Intelligence, forget the key, quit or replace the local app. No remote project writes. |
| Peak load | DEFERRED | The test suite exercises 12,000 matching lines. Validate review latency during a full call with consent. |
| Recurring correctness | DEFERRED | Pull requests run regression tests. Add scheduled synthetic checks for audio and signed-in Codex compatibility. |
| Ownership | PASS | Shaheer Shoaib owns the personal build and project. |

Copyright (c) 2026 Shaheer Shoaib. Apache License 2.0. See [LICENSE](LICENSE).
