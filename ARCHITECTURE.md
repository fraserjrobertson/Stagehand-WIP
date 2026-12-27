# StageHand: architecture

The goal is natural, unscripted demo operation, learned by demonstration, across any software, including native apps. This project is the first milestone: a native macOS prototype that **listens locally, observes one chosen window read-only and predicts the presenter's next interaction privately, or says why it would hold**. It never acts.

StageHand grew out of an earlier speech-cue prompter, whose packs and settings stay separate.

## Principles agreed in the design review

### One controller, sole authority
- Speech, screen observations and recordings are **evidence**. Only the controller may authorise an interaction, and only one at a time.
- Modes are kept apart: teaching (observe a human), passive prediction (predict privately, never act), assisted live demo and manual control. Manual control suspends automation.
- Stop cancels pending work immediately. It never assumes that effects already issued have vanished.

### Requests are revisable and versioned
- Keep separate records of:
  - what was said, including revisions
  - what is intended: outcome, ordered audience stops, values, scope, exclusions and the point to stop
  - what is observed: identity, state and freshness
  - what is in flight
  - what is permitted
- New speech is resolved as one of: continuation, correction, replacement, narration or unresolved.
- Results for an older request version are ignored.
- A manual change invalidates the plan.
- Silence grants nothing. Word lists, timing or model scores alone never authorise visible progress.

### Binding the target
- A named target that isn't visible never becomes "any". "Any" is taken only when said, and stays within approved scope.
- The type of screen is kept separate from which record it shows and the state of any form.
- Hover is weak evidence. "This", with hover and selection disagreeing, holds.

### Effects
- External or unknown effects need explicit presenter confirmation, tied to the exact action, record and values. A change of context voids that confirmation.
- A risky word is a warning signal only. Its absence proves nothing.
- After an uncertain dispatch, check independently or pause. Never retry blindly, and never learn success without a verified outcome.

### Discovery (observation)
- Observe only the chosen surface, in an enabled mode.
- No exploratory clicks, crawling or capture of raw keystrokes. Secrets are excluded.
- Each observation carries its source, scope, freshness and **missing evidence**. Something unseen is not therefore absent.
- Adapters differ in what they can supply. Browser, native and pixel-only adapters each declare what they can and can't see.
- Discovery never authorises or dispatches anything, including direct "click X" speech.

### Learning
- Original demonstrations are kept as evidence, separate from learned rules and from live state.
- Before, action and after differences are stored minimally and redacted locally, with narration alignment, where each came from, exceptions and scope. No raw audio and no full pages are retained by default.
- Observed examples, proposed rules and verified capabilities are kept distinct.
- One success supports only that specific case. Inputs are told apart from branches by contrasting examples or a targeted teaching question.
- Imported packs are reversible hints. Closers, shortcuts and backups learned earlier stay quarantined until verified.

### Planner (future)
- Turn the latest request into ordered audience stops, each with acceptance conditions it can observe, plus the facts that must be preserved.
- Work backwards from each stop through actions that can establish the missing facts. Then simulate forwards from the actual context, tracking which facts are required, established, invalidated or unknown.
- A shortcut may skip only prerequisites verified true for this request.
- Routes are ranked by reliability in this context, then fewer open dependencies, then less audience disruption, then time.
- Search is bounded. A safe, taught observation may be proposed with explicit branches. Effects are classified by action together with current state: navigating away from a file with unsaved changes is a write.
- Planning distinguishes: no known route, conflicting evidence, a search limit reached, and impossible.

### Native constraints
- A dedicated macOS app, built with SwiftUI and AppKit, using Apple's own frameworks.
- Everything runs on the Mac. There is no required cloud AI, no external runtime, no browser-automation package, no embedded browser as the shell and no silent server fallback.
- Real software is observed in its own windows.
- Speech must be supported on the device, with every request set to `requiresOnDeviceRecognition`. Only the locale the presenter chose is used. Otherwise listening is clearly unavailable, and typing still works.
- No generative model sits on the required path. An optional local model may only be compared against the rules on the same held-out cases.

## In scope now (milestone 1, built here)

| Part | Where | What it does |
|---|---|---|
| Decision core | `Sources/PassiveCore` | `Interpreter`: requests and exclusions (negation by clause), names, "any", pointing words. `Predictor`: checks the window, the age of the observation and the request, and any manual change; binds the record; chooses the control; flags effects. `Session`: request versions and late results. No app vocabulary, no I/O. |
| Values | `PassiveCore/Values.swift` | Dates and numbers heard, normalised. Carried over from the earlier prompter app's date handling: spelled-out ordinals, and the next occurrence when no year is said. Weekdays are anchored to today. Number words are read, and numbers aren't taken from inside dates. Values are shown, never typed. |
| Older packs | `PassiveCore/LegacyHints.swift` | Reads a **copy** of an older pack, chosen by the presenter, as unverified hints: cues, candidate controls and candidate values. Addresses, page-position and picture steps, typing, waits, shortcuts and backups are dropped or ignored. The guard flag is never trusted, and an absent flag doesn't mean safe. A hint adopted after review always has an unknown effect, so it needs confirmation. |
| Speech | `PassiveAdapters/LocalSpeech.swift` | `SpeechPreflight` fails closed. `LocalListener` starts only on an explicit Start, makes every request on-device and stores no audio. |
| Observation | `PassiveAdapters/WindowObserver.swift` | A read-only Accessibility snapshot of one chosen window, identified by its app, position and size. Trust is checked without prompting, and the window list is read only when asked. Hover is listed as missing. |
| Rehearsal | `Sources/PassiveRehearsal` | A made-up screen with toggles for selection, pointer, row buttons, duplicate buttons, front window, lookalike window, age, manual change and hidden selection. 16 examples with expected answers. Uses the same predictor. No permissions. |
| App | `Sources/PassiveProof`, `scripts/make-app.sh` | Opens on Rehearsal. The Live tab has numbered opt-in sections, a typed fallback, hint review, and predictions with the observation's age. A standalone `.app` with a proper Info.plist. No action executor. |
| Fixtures | `Fixtures/` | An offline web page, the native `FixtureCRM` app with its `--second-window` lookalike, and a synthetic pack. |

| Teaching and planning | `PassiveCore/Teach.swift` | `Teacher` turns teaching evidence (the facts before and after each interaction) into a skill with slots for the record and values. It records what the skill needs, what it brings about, and a check for each step. `Asking` reads requests and corrections, where a correction changes only what it names. `Planner` composes separately taught skills by working back from what they need. It skips a skill only when its result is verified as already true. A skill with an effect only appears when it's asked for, and then it needs confirmation. `Rehearser` runs one step at a time against a `World` and checks each step. Facts are only keys and values: there's no app vocabulary. |
| Window identity | `PassiveCore/Identity.swift` | Position and size aren't identity. If another window of the same app, with the same title, sits in the same place, the observation is marked `identity`-uncertain and the predictor holds with `wrongWindow`. |
| Teach world | `PassiveRehearsal/TeachWorld.swift` | A made-up bookings app with its own state (the independent check), plus a "slips to the next row" fault, the rehearsal-only `SkillBook` saved apart from packs, and three demo lessons. |
| Permissions | `PassiveAdapters/Permissions.swift`, `PassiveProof/PermissionsView.swift` | Reads the state of Accessibility, Microphone and Speech Recognition without prompting. macOS's prompt is shown only from that permission's button, or from the `--ask-first-permission` launch argument. A source gate keeps prompting out of every other file. |

| Stage | `Sources/PassiveStage`, `Sources/PassiveProofStage` | `StagePack` holds the isolated sample (records, tabs, fields and buttons, with protected buttons marked `external`), lessons given as demonstrations, and a script. `SampleWorld` is the sample's own state: protected buttons do nothing on stage. `StageDirector` handles speech and typing alike:<br>• repeats within 3 s are ignored, and so is anything while you've taken over<br>• corrections are applied<br>• it plans with `Planner`, then plays one checked step at a time<br>• it stops before any protected step, with the steps before it played in order<br>• it pauses, goes back, resets, and drops the queue on a manual action<br>The app has two windows: the console (private log) and the audience (the sample only). `--smoke-test <file>` plays the script, records which windows are visible and the final state, saves a picture of the audience window, and quits. |
| Language fixes | `PassiveCore/Teach.swift` | Hedged clauses ("we could send it") are mentioned, not asked for. When several cues fit a clause, only the best-fitting ones count. A name shared by several records holds with "Which one?". Days and months aren't names. A date on screen during a lesson becomes a slot. A value said alongside a negation doesn't pull in a value-taking skill. |

| Navigation (opt-in) | `PassiveCore/Navigation.swift`, `PassiveAdapters/NavAccessibility.swift`, `PassiveAdapters/NavActuator.swift`, `PassiveProofStage/Navigate.swift` | **Eligibility:** an eligible control is either a tab (an AXRadioButton with the tab subrole or a tab-group parent) or a link (same scheme and host, with no query). Its label must not include words like send, delete or buy. Buttons are never eligible.<br>**Lessons:** cues plus ordered steps, each with a check ("selected", or a landmark text). Approval is explicit, and lessons are revalidated per window and session.<br>**`NavSession`:** pins a window, plans from cues using the same `Asking` (negation, corrections, best-fitting cue), and ignores repeats within 3 s and anything while you've taken over. It only predicts until it's rehearsed and armed. It checks all the gates at each press, verifies each step with a timeout, never retries, and disarms on any doubt.<br>**Dispatch:** async on the main actor, waiting in 0.1 s cancellable sleeps; a generation counter, bumped by stop, manual change, takeover or a new request, ends older work. Changing the window picker after pinning un-pins.<br>**`NavActuator`:** the codebase's only `AXUIElementPerformAction` call (`kAXPressAction`), reached only from the adapter's unique re-find. |


## Test gates (`swift test`, 90 tests)

1. **Labelled scenarios.** All 23 are correct, and the answer key is kept separate from the scenarios. Wrong-target and unsafe proposals are counted separately, and both must be zero.
2. **Regressions:**
   - duplicate controls in one row hold
   - two records with the same name hold
   - a request too old to act on holds
   - an observation from well after the request holds
   - a named record that's gone from a fresh observation never binds to another record (this was a real bug: "Alex Chen" matched Alex Moore)
   - nothing stale, lookalike, behind another window or changed by hand is ever proposed
   - every rehearsal example does what it says
3. **Values.** Dates, weekdays, "tomorrow", ordinals, number words, and no numbers taken from inside dates.
4. **Older packs.** Only synthetic older-pack JSON is used. Dropped steps and ignored flags are reported, and anything that isn't a pack is refused.
5. **Effects.** An external or unknown effect is never proposed without confirmation, and an excluded capability is never proposed. A late result is ignored.
6. **Teaching and planning:**
   - skills are generalised, with no taught record or date left in them
   - composition for a new record and date, checked against the made-up app's own state
   - Friday (2026-12-25) versus Monday (2026-12-28)
   - "Flat 12 on 13 January" gives record Flat 12 and date 2027-01-13, with no stray number and never Flat 21
   - a correction changes only what it names, and with nothing pending it isn't a request
   - a conflicting request holds; a protected send pauses until confirmed
   - a wrong record in the app pauses at that step and goes no further
   - an unseen, unnamed or ambiguous record holds
   - lessons are saved apart from packs and can't be loaded as one
   - an exact overlapping lookalike window holds
7. **Speech preflight.** Only the locale asked for, only on-device, only when authorised. Otherwise it's unavailable.
8. **Source gates:**
   - no action executor (no AX perform or set, no CGEvent, no AppleScript, no processes)
   - no network, WebKit, MultipeerConnectivity or FoundationModels
   - every speech request on-device
   - no fixture names in the core
   - permission prompts only in Permissions.swift and the speech request
   - exactly one press, in NavActuator.swift, reachable only from NavAccessibility.swift; the Watch adapter never presses
9. **Navigation (mock window):**
   - eligibility rules
   - off by default; predicts only until rehearsed and armed
   - only approved lessons from this app are used; saved lessons need revalidation
   - positive cases: a tab, a second cue, an ordered path with a same-site link, typing with the target directly behind the console
   - negative cases (each holds, disarms, and presses nothing more): a switched, moved or ambiguous window; lost focus; speech without focus; a stale observation; a stale request; a duplicate or missing control; no outcome (not retried); a change made by hand between steps; takeover; stop; mode turned off
   - negation, correction, repeats and narration
10. **Cancellation (slow mock app, outcome arrives late):** Stop, a change by hand, taking over and a revised request each end the operation before its next press, and the late result isn't counted; a newer operation supersedes an older one; a landmark already showing isn't success; links act only when reviewed and on the reviewed page; effectful link addresses are never eligible.
11. **Cue routing:** each cue goes to the sample or to navigation, never both.

## Not yet verified (needs a person at this Mac)

- **The `.app` has been built and its Info.plist checked, but it hasn't been opened.** The rehearsal logic is covered by tests, but the window itself hasn't been looked at.
- **Ad-hoc signing changes with every build.** The Accessibility permission may have to be granted again after a rebuild. Distribution beyond this Mac needs a Developer ID.

- **Accessibility trust.** Grant it to the built app, then confirm observation of FixtureCRM and of Safari showing `Fixtures/web/records.html`. Nothing should be pressed. Distribution question: this is unsandboxed SwiftPM. A sandboxed App Store build can't use Accessibility for this.
- **Safari's accessibility tree.** Check whether it exposes rows, per-row buttons and `aria-selected` as `AXRow` and `AXSelected`. The mapping is untested.
- **Speech.** Allow speech recognition, choose an installed locale, then verify on-device recognition with the network off. Measure time from phrase end to stable transcript, cold and warm, median and p95. Only decision time is measured so far.
- **The decisive negative test.** Run `FixtureCRM --second-window` with the lookalike in front, and check the console holds `wrongWindow`. The chosen window is identified by its position and size as well as its app, because two windows can share a title. If the chosen window moves, observation fails closed until it's chosen again. That's safe, but it may annoy the presenter.

## Future work (not built)

- The teaching recorder, with before, action and after evidence. Contrastive learning of inputs versus branches.
- The planner described above. The assisted live mode, with confirmation and one authorised interaction at a time.
- A pixel-only adapter. Hover evidence. Record keys where the interface offers them.
- An evaluation harness on recorded, independently labelled sessions on two unrelated interfaces, comparing the rules against an optional local model.
- Migration of the earlier prompter app's packs as quarantined hints.
