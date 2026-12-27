# StageHand (work in progress)

Does the clicking in a software demo while you talk. Show it the route once, then during the demo it listens for your cues and moves to the right screen when you get there.

Built because demos go better when you're not hunting for the next button. Not a developer: it was built with AI (Claude), one problem at a time, and tested against a real web app in Safari.

**Status: works, but rough.** Recording a route and having it navigate in Safari works. Plenty of edges haven't been tried yet.

## What it does

- **Learns by watching.** Type or say a phrase ("let's look at the residents"), press Record, click through your app, press Save.
- **Listens while you present.** Speech is recognised on your Mac. Nothing goes to a server.
- **Only navigates.** It won't press anything that sounds like it changes data: send, delete, add, sync, settings, download and so on. If it isn't sure, it stops rather than guesses.
- **Rehearse first.** "Try it" shows what it would do without clicking. Going live is locked until you've done that. Esc stops it.
- **Copes with awkward web apps.** Apps that draw their own buttons (React Native Web and similar) work, not just normal links and tabs.

There's also a made-up sample app built in, so you can try the voice side without pointing it at anything real.

## Running it

Needs macOS 14 or later and Swift (Xcode or the command line tools).

    ./scripts/make-app.sh     # builds dist/StageHand.app
    swift test                # 85 tests

Open `dist/StageHand.app`, then:

1. **Allow it** in System Settings › Privacy & Security: Accessibility, Microphone and Speech Recognition. It never asks for these by itself.
2. **Navigate tab:** switch on "Let Stage move around my app" and pick your browser window.
3. **Teach it a route,** press Try it, then Go Live.

## Things to know

- It's signed only for your own Mac, so every rebuild means allowing those permissions again. Annoying, but that's macOS.
- Lessons are saved in `~/Library/Application Support/PassiveProof/`. It used to be called Passive Proof.
- Only tested in Safari so far.
- Design notes, including every safety check, are in [ARCHITECTURE.md](ARCHITECTURE.md).

Broken? Better idea? Let me know.
