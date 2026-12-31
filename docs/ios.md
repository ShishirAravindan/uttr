# uttr on iPhone

*What it takes to have uttr where the iPhone's own dictation key is, and a proof of
concept that does it on an iPhone SE (3rd generation).*

This is a proof of concept on its own branch. It is not part of a release.

## Short answer

An app can't replace the microphone key on Apple's keyboard, or give Apple's dictation a
different speech model. An app can add its own keyboard, one tap of the globe key away, and
that keyboard can now do what ⌥L does on the Mac: press, speak, press, and the text is at
the cursor. Speech stays on the phone and the app you're in never leaves the screen.

The hard part was the microphone. iOS refuses to start audio recording in a keyboard's
process, even with Full Access. Until recently every dictation keyboard worked around that
by opening its own app, and since iOS 26.4 you have to swipe back by hand. There is now a
better way, and the proof of concept uses it.

## Ways to record

| Way | What happens when you press | Cost while you aren't using it |
|---|---|---|
| **A web view inside the keyboard** (chosen) | The microphone opens in place | None. It closes when you press again |
| The app holds the microphone open in the background | Instant, while a session lasts. Otherwise iOS opens the app and you swipe back | An open microphone and its orange dot, for minutes or hours |
| The app opens for each dictation | Two app switches | None |
| Action button or a Control | Starts recording in the background, with a Live Activity | None. The iPhone SE has no Action button, and whether this works from the background is not settled |

The design note on ambience (branch `design-notes`) asks what a tool charges when you aren't
using it. A microphone held open in the background is a belief you have to keep holding: *it
is on, but it is only waiting.* That rules out the second row even though it is the most
common one. It would also be continuous listening, which needs its own product decision.

The web view works because WebKit records in its own process, not in the keyboard's. A
small page inside the keyboard asks for the microphone and hands the audio back. Nothing is
loaded from the network. Two other projects report it working on real iPhones:
[ios-keyboard-dictation](https://github.com/stephancill/ios-keyboard-dictation), which the
code is adapted from, and [voice2text](https://github.com/lucharo/voice2text/issues/243),
which measured it on an iPhone 16 Pro with iOS 27.2.

**The risk:** Apple documents each part but not the combination. A future iOS could stop it,
and App Review's position is unknown. That is fine for your own phone. It needs an answer
before an App Store release.

## Back Tap test

The web view works around iOS instead of using it, so the next candidate has no keyboard at
all: double-tap the back of the phone, speak, double-tap again, paste. `DictateIntent` is an
`AudioRecordingIntent`, Apple's way to record without opening the app, and AVAudioEngine
records in the app's own process with the iPhone's microphone, even with AirPods in.

Whether iOS lets an app that isn't on screen open the microphone this way is the open
question. Apple doesn't document it, and the projects that tried it report refusals or
haven't confirmed it on a phone. A press therefore tries three recipes and logs what iOS
answered to each. To run it:

1. Install with `Tools/ios-install.sh`, open uttr, allow the microphone and download the model.
2. In Shortcuts, make a shortcut with uttr's Dictate action.
3. Choose it in Settings → Accessibility → Touch → Back Tap → Double Tap.
4. Try it twice in another app: once just after using uttr, once after swiping uttr away.
5. Copy the results from the Back Tap test section in uttr.

The Dictate control in Control Center runs the same action. The keyboard stays until this
test has an answer.

## What the iPhone SE decides

| The phone | What follows |
|---|---|
| 4 GB of memory, and a small unpublished share of it for keyboards | Parakeet 110M by default. It uses about 25 MB inside a keyboard, [reported by a FluidAudio user](https://github.com/FluidInference/FluidAudio/issues/1179). Parakeet v3, the Mac's default, is there to try |
| A15 Neural Engine | Fast enough for v3: FluidAudio measured a first load of about 5 s on the iPhone 13, which has the same chip and memory |
| No Apple Intelligence | No Tidy dictation or Instruct with Apple's model. The Mac's other choice, a local server, is only reachable on that Mac |
| 4.7-inch screen | 260 pt high, the same as Apple's keyboard with its suggestion bar, so the page behind doesn't jump |
| Home button | The keyboard draws its own globe key, which newer iPhones get from iOS |
| No Dynamic Island or Action button | The mark on the keyboard is the only status there is |

Parakeet 110M is English only. FluidAudio reports 3.0% word errors on LibriSpeech, which is
clean read speech; expect more on yours.

## Carried over from the Mac

| On the Mac | On the iPhone |
|---|---|
| ⌥L starts and stops | The mark starts and stops |
| The mark in the menu bar is the only status | The same mark, drawn by the same code (`MarkLayers`), on the key itself |
| Nothing is shown until the text is ready, then it arrives in one paste | The same: one insertion, never partial words being rewritten in your message |
| A new recording can start while the last is still being written | The same, in the order spoken |
| Paste only if the same app is in front | Insert only if the keyboard hasn't gone away. Otherwise the text waits in Last result |
| Last result tile copies | Last result tile inserts, since a keyboard can |
| Sounds | A tap you feel. The design note's objection to sounds is that the room hears them |
| Settings window | The app: setup, model, history. No reason to open it afterwards |
| Warm paper and ink colors, 12 pt tiles | The same tokens, on iOS's own keyboard background |

Three things differ on purpose:

- **There are no letter keys.** uttr doesn't replace typing on the Mac either. The keys that
  are there repair or send what you said: space, delete, return, and the globe that leads
  back to Apple's keyboard. Sliding along the space bar moves the cursor.
- **You can speak while the model loads.** The Mac makes you wait, but it loads once a day.
  iOS ends keyboards often, and a wait each time would be felt.
- **Words appear when something needs you.** The mark alone can't say "turn on Full Access".

## How it works

```
uttr iOS (the app)                    uttr Keyboard (the extension)
  asks for the microphone               WebMicrophone    records through WebKit
  downloads the model  ── App Group ──▶ PhoneSpeechModel runs Parakeet
  shows history        ◀─────────────── DictationSession orders it all, inserts text
```

| Path | Responsibility |
|---|---|
| `iOS/Keyboard/WebMicrophone.swift` | The hidden page, 16 kHz audio, start and stop. The page closes the microphone by itself if the keyboard goes quiet for 3 s |
| `iOS/Keyboard/KeyboardViewController.swift` | iOS keyboard lifecycle, text insertion, measurements |
| `iOS/Shared/DictationSession.swift` | Press, record, transcribe, insert. No UIKit, tested by `Tools/test.sh keyboard` |
| `iOS/Shared/PhoneSpeechModel.swift` | Parakeet from the shared folder |
| `iOS/Shared/KeyboardView.swift`, `PhoneMark.swift` | What you see |
| `iOS/App/` | Setup, model choice, history |

These files are shared with the Mac app: `DesignTokens`, `MarkGeometry`, `MarkLayers`,
`HistoryManager`, `QuickControls`, `SpeechModelStatus`, `Logger`.

Details that matter:

- **The model is loaded directly, not through FluidAudio's loader.** That loader deletes the
  model and downloads it again after any failed load. In a keyboard short of memory that would
  discard a good download.
- **iOS ends a keyboard that uses too much memory, without telling it.** Work that never
  finishes leaves a count behind. After two, the keyboard says so and stops trying by itself.
- **Full Access is required.** iOS ties the microphone, the shared folder and haptics to it.
  iOS warns that a keyboard with Full Access can send what you type. This one has no letter
  keys and never uses the network. The app uses it only to download the model.

## Install it over USB

You need the Mac with Xcode 26.4 or later, signed in to your Apple account
(Xcode → Settings → Apple Accounts).

1. Connect the iPhone, unlock it, and tap **Trust**.
2. Turn on Settings → Privacy & Security → **Developer Mode**. The phone restarts. The option
   appears once the phone has been connected to a Mac with Xcode open.
3. From this branch, run:

   ```bash
   Tools/ios-install.sh
   ```

   Or open `uttr.xcodeproj`, choose the **uttr iOS** scheme and your iPhone, and press ⌘R.
4. If iOS says the developer isn't trusted, go to Settings → General → VPN & Device
   Management and trust your account.

The project signs with team `2JA378N26R`, as the Mac's Debug build does. For another team,
use `--team YOUR_TEAM_ID`, and if Xcode says an identifier is taken, change
`io.github.Rakk301.uttr` in the two iOS targets, `iOS/uttr-iOS.entitlements` and
`SharedStore.group`. With a free Apple account the app stops opening after 7 days; install
it again to renew it.

Then open **uttr** and work down **Set up**: allow the microphone, download the model
(227 MB, keep the app open), turn on the keyboard, turn on Full Access. Tap the field under
**Try it**, hold the globe key, and choose uttr.

## What to find out on your phone

The Simulator has no Neural Engine and no usable microphone, so these need the real thing.
After each dictation the app shows its numbers under **Last dictation**.

| Question | Good | If not |
|---|---|---|
| Does the microphone open in the keyboard? | Under 1 s to first audio | Stop here: the approach depends on it |
| How long is the first load, and later ones? | Under 10 s, then about 1 s | Load at the first press, not when the keyboard appears |
| Does Parakeet v3 fit? | Several dictations with memory left | Keep 110M |
| Is 110M accurate enough for how you speak? | Few corrections | Another reason to make v3 fit |
| Do two dictations in a row, a call, and a locked screen behave? | Nothing lost, microphone closed | Fix before anything else |

## From here to a product

1. **Prove it on the phone.** The table above.
2. **Ask App Review early.** A TestFlight build with this microphone approach settles the
   largest unknown before more is built on it.
3. **Make v3 fit, or decide it won't.** FluidAudio also publishes a smaller v3 encoder
   (299 MB against 446 MB). If that doesn't fit either, multilingual dictation needs a newer phone.
4. **First run.** A download that continues in the background, and the setup steps in one
   guided pass. The design note already names first launch as the part most in need of care.
5. **Tidy dictation** on phones with Apple Intelligence. `TextCleanup` can be shared.
6. **Then distribution:** App Store account, privacy labels, release workflow, Debug identity.

Not proposed: letter keys, background listening, sending audio to the Mac or a server.
