# Counterexample

Counterexample helps you decide when to speak up in a meeting. It runs in the Mac menu bar, checks a claim against the conversation and any sources you connect, and suggests a line you can say out loud. When the evidence supports it, you get a concrete example to follow up with. You can open the source before you use it.

> **Someone says** “Ticket scans tell us exactly how many people came.”
>
> **Say this** “We counted passes. Do we know how many people came in on each one?”
>
> **For example** “One family pass admits a whole household.”

This fictional example assumes the admission policy is available. If the team has already counted everyone at the door, Counterexample can stay quiet.

## Try it

Build with Xcode, Swift 6.2 and the macOS 26 SDK on a Mac running macOS 26. The build downloads and verifies a speaker model.

```sh
./build.sh
open dist/Counterexample.app
```

Open the menu bar icon, choose **AI settings** and select your provider. Start a **typed meeting** to try a claim without capturing audio. Enable the provider for that meeting or opt in to automatic reviews.

- **Live** follows the conversation. Scroll back to see each statement, response and evidence together.
- **Check** investigates selected text anywhere on your Mac with **Control + Option + Command + C**.
- **Memory** lets you revisit saved transcripts, questions and evidence.

## Privacy and accuracy

Start listening only with everyone’s consent. Cloud reviews can send recent turns and relevant excerpts to your provider, even with Memory off. Connecting a Git folder is optional. A matching commit can show what changed. It cannot prove how long it took.

See the [user guide](docs/guide.md) for provider choices, permissions and troubleshooting. Run `swift test` for local checks. The [development guide](docs/guide.md#development) covers generated audio and opt-in tests.

## License

Copyright 2026 Shaheer Shoaib. [Apache License 2.0](LICENSE) covers the author’s work, including earlier revisions. See [NOTICE](NOTICE) for attribution and third-party terms.
