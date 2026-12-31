# AGENTS.md

This file guides coding agents, whichever one, working in this repository. CLAUDE.md only imports
it, for Claude Code. [CONTRIBUTING.md](CONTRIBUTING.md) is the same for people.

Araso is a macOS InputMethodKit input method: the user types on QWERTY and Araso decides per
word whether it is English, Korean (2-set) or Japanese romaji (kanji through macOS's own engine, AzooKey where it can't be loaded, or Google Japanese Input's by choice: `GoogleJapaneseConverter`, Mozc's session protocol over Mach, `Mozc.swift`). README.md
(Korean, the main one) and README.en.md (English) cover the keys, settings files, accuracy numbers
and data licenses; read one before changing behavior users see, and keep both in step. The website,
https://nyttastudio.com/araso/ (Korean only), lives in `araso/` of the nyttastudio/nyttastudio.com
repo (Cloudflare Pages); keep its copy in step too. CONTRIBUTING.md (Korean) and CONTRIBUTING.en.md,
with the issue and PR templates in `.github`, tell contributors how to build and check a change;
keep them in step with this file (AGENTS.md only points here). A contributor's PR starts from an
issue the maintainer labeled `accepted`; `.github/workflows/issue-first.yml` comments on one that
doesn't link such an issue (`.github/scripts/issue-first.sh`, `DRY_RUN=1` to try it). Labels are listed in
`.github/labels.yml` (kind, status, `area: …`); `.github/workflows/labels.yml` syncs them, labels an issue
from its form's area dropdown and a PR from its linked issue and changed files (`.github/scripts/labels.sh`,
`.github/labeler.yml`); add a label to labels.yml, never only on GitHub. CI runs only what a change can
affect: `windows.yml` and `linux.yml` have path filters (keep them in step when a build starts reading
another folder; linux/ builds `windows/common`), and `ci.yml`'s `test`, a required check, is skipped by its
`changes` job rather than filtered out, since a required check that never starts blocks the merge. Building needs Swift 6.2 (Xcode 26),
which `swift-tools-version` in Package.swift says.

## Commands

```sh
swift build                                  # debug build of everything
swift test                                   # all tests (Swift Testing, ~7 s)
swift test --filter MixedWordTests           # one suite; --filter 'MixedWordTests/splitsEnglishPlusParticle' for one test
scripts/install.sh                           # release build + --selftest, install to ~/Library/Input Methods, enable, restart menu agent
                                             # (asks reinstall/clean/uninstall when already installed and a tty exists;
                                             #  --reinstall | --clean | --uninstall [--delete-data] to choose)
scripts/release.sh                           # universal build → build/release/Araso{,-<version>}.{zip,pkg}
                                             # (ARASO_APP_SIGN / ARASO_PKG_SIGN / ARASO_NOTARY_PROFILE: Developer ID, notarization)
swift run araso-cli -v "dkssud hello"     # English/Korean decision with scores
printf 'keys\tprevious\n' | swift run araso-cli --decide --japanese   # previous: english|korean|japanese|empty
printf 'きょうは\n' | swift run araso-cli --convert                    # AzooKey candidates (ARASO_ENGINE=apple: macOS's)
printf 'Arasork\n' | swift run araso-cli --split --japanese          # the particle splitter's readings and lead
python3 tools/eval_text.py .build/release/araso-cli --japanese --list README.md   # accuracy on this repo's Korean prose
tools/prepare.sh [--models]                  # held-out accuracy (downloads into tools/data, gitignored)
scripts/typing-test/run.sh                   # real key events into the settings window's typing pane through the installed app
scripts/record-demo/record.sh                # the README demo's footage: real typing into Safari through the installed app
scripts/record-demo/render.sh                # → docs/media/demo.gif and build/demo/web/demo.mp4 + poster (the website's araso/)
/usr/bin/log show --last 10m --predicate 'subsystem == "com.nyttastudio.inputmethod.Araso"' --info --debug
                                             # (debug lines are kept only after, once: sudo /usr/bin/log config --mode "level:debug,persist:debug"
                                             #  --subsystem com.nyttastudio.inputmethod.Araso; without it, while reproducing:
                                             #  /usr/bin/log stream --predicate 'subsystem == "com.nyttastudio.inputmethod.Araso"' --level debug)
windows/scripts/check-cross.sh [x86_64|x86|aarch64]   # Windows C++ (text service + host) built with zig, here
linux/scripts/build.sh [--test] [--tar]       # on Linux: bridge + fcitx5 addon + araso-settings → build/linux/package
linux/scripts/typing-test/run.sh              # with Docker (a Mac too): that, then real typing on a clean Ubuntu (Xvfb)
swift windows/scripts/make-icon.swift [--slash] windows/Resources/Araso.ico
```

- `scripts/typing-test/run.sh` and `scripts/record-demo/record.sh` take over the keyboard, pointer
  and focus for about a minute; record.sh also records the whole screen. Don't run them
  while the user is using the machine.
- Use `/usr/bin/log`, not `log`: zsh's builtin `log` shadows it and prints nothing.
- A change only reaches real typing after `scripts/install.sh`. A copy started with `open` or from
  `build/` never gets IMK connections; macOS has to launch the installed bundle itself.

## Architecture

**Targets.** `ArasoCore` holds all the typing logic and is what the tests cover. `Araso`
is a thin IMK layer over it. `araso-cli` is for tuning and evaluation.

**Decision chain** (built in `Runtime.makeEngine`): `DictionaryEngine` (`UserDictionary.swift`,
dictionary.json: a correction made twice or a word added by hand wins; one correction is `weak`,
passed down as `DecisionContext.nudge` and worth `correctionBias`, and expires after 30 days unless
corrected or typed again; lexicon.json of 0.1.16 moves in on first read; a winning word with a
particle after it, `withParticle`, splits too: 촉매를, ghostty에, hogeで, under `ParticleSplitter`'s
guards; an entry limited to apps applies to the keys as a whole, by `DecisionContext.app`) → `SplittingEngine`
(`MixedWord.swift`) → `HeuristicEngine`. Plan for the rest of the dictionary: `docs/user-dictionary.md`.
- `SplittingEngine` handles English + Korean particle (`github에`), a single letter + particle
  (`xdp` → `x에`, not 도/나 after a lowercase letter), English + whole Korean word (`hello월드`,
  using `Data/korean_vocabulary.txt` plus `KoreanModel.loanwords` (developer and product words the
  2018 subtitles lack: 깃허브, 노션), which `HeuristicEngine` also uses for its Korean word floor;
  its words seen under 10 times, `isRareVocabularyWord`, count for that floor only) and English + Japanese particle
  (`githubで`), and a word that kept digits, `-` or `_` (`decideJoined`: k8s, utf-8, 안녕1, mp3 + 를, read piece by piece,
  each English unless its Korean score leads its English one over all its keys by `Weights.identifierCost`,
  plus `oneSyllableInIdentifier` for one syllable not counted around a number (`numberWords`: 제1장, 3월5일),
  tuned on #39's kind of data: cmd0, en_s2c, src_dir stay as typed, 옵션1, 보고서_최종 don't; `InputSession`
  keeps them in a word shown as English or Korean, kana still waiting for a vowel, or a single letter,
  instead of committing; not on 3-set). Its decisions have confidence 0.98 (`SplittingEngine.confidence`), above Strict
  (0.97), so they split in a strict app too.
- English + particle, Korean or Japanese, and English + Korean word are decided by
  `ParticleSplitter`: the split is one more reading, scored per keystroke against the whole token
  as Korean (a vocabulary word, or one with a particle, gets a floor), as unknown English and as
  kana, from word and particle log-probabilities (`Weights`). An acronym or name and a Korean word
  (`PC카톡`) switch language at `switchCost`; an ordinary word and a Korean word (`hello월드`) pay
  `wordSwitchCost`, tuned so no word of `en_50k.txt` splits; that cut is also the bar a particle split
  has to clear, at the same cost (Lega + 새를 must not bar Legato + 를). An unknown word written as a
  name (a capital, then lowercase: Araso, Esc, Qt) pays no `unknownFront` before a core particle
  (`afterNameParticles`: not 도/나/이 or an ending, whose keys end names: Neleh, Kursk, Jordi, Thiago;
  after Korean, 도/나/이/이나 are included too so `Raycast나`, `Esc도` split). Two-letter consonant-only
  lowercase listed acronyms (`ms`, `kb`, `px`) and two-letter TitleCase names (`Qt`) also split before
  Korean particles when the front doesn't read as clean Hangul, and broken Hangul (stray jamo mixed
  with syllables: `ㄴ노로`, `ㅋ노의`, `ㅡㄴ입니다`) pays `Weights.brokenKorean` so `ssh로`/`zsh의`/`ms입니다`
  split while Korean typos (`ㅂ책은`) stay Korean. What's left as shape checks there:
  clean romaji and Korean throughout stay whole, and an acronym a lingering Shift could explain
  (`TM`, `EU`) needs an unseen syllable (`뗘`) and a known word after it. Fix a wrong split there,
  by the scores or the word lists, not with a rule for the case; the weights were tuned with
  `tools/eval_particles.py` and the wrong-split checks below.
- Keys typed straight after Hangul (`DecisionContext.hangulBefore`, read when a word starts, empty in a URL and
  after a mid-word split) that go on from it (`SplittingEngine.continues`: a listed word runs across, 환 + 영합니다,
  or they are its particle or ending, 골랐으 + 면) aren't split and are judged as after Korean, nudged where a word
  runs across. An everyday English word there (너an, 삼성go) still wins or needs the Hangul to be a listed word.
- `HeuristicEngine` scores the keys per keystroke as English, Korean and Japanese, then nudges
  toward the previous word's language (or, when a single foreign word sits inside a sentence of
  another language — `[A, A, B]` with `A != B`, `DecisionContext.earlierLanguage` from
  `InputSession.recentLanguages`, e.g. `머지하지 말고 rebase 해`, `I love 한글 so`, `これは API それ` —
  softens `B`'s pull to `0.25x` and keeps `0.5x` from `A`), less (`switchBiasFactor`) when the keys are a word of
  another language: a known English word (not a rare one, SCOWL above `extraLevel`, against a
  Korean word on the same keys: `ths` 손), a known Korean word, or clean kana of 4+ at
  `japanesePhrase`'s score (`inumanisentaku` after English). In Japanese context, clean 2+ kana
  words of 3+ keys in `Data/japanese_words.txt` (Tatoeba train split) get `japaneseKnownFloor`
  (any listed word against unknown or rare SCOWL 40–50 English; `JapaneseModel.isCommonWord`,
  count >= 135, against SCOWL 20–35; never against core SCOWL 10). A dictionary word with a capital on
  a Korean shift key inside (`wOrk`, 쟤가) gets no English floor.
- `render(_:as: .mixed)` uses the engine's split when the engine makes one, else the plain
  particle split (what an Esc-forced mixed reading shows).

**`InputSession`** is one state machine per text client, behind the `TextClient` protocol (the
tests use `FakeTextField`). It owns the preview and hysteresis, commits, Esc reading cycling, the
"flip the word just committed" window, kana-kanji conversion and live conversion.
- The flip window (`lastCommit`) stays open over symbols, digits and a space typed after a word a
  symbol or digit ended (`world. `, `world?! `, `안녕.12`: `Committed.followed(by:)`), not over the input method's own symbols
  (Japanese ones after Japanese, a closing bracket, a URL); Delete then takes back one character.
  The macOS ← after a switch there leaves the caret inside the boundary: `caretMoved` puts the rest
  over itself, back at the end, and marks from there (`startFixingCommitted(afterCaretMove:)`).
- Some splits happen here, not in the engine, because the part after the split keeps composing
  (the Japanese half needs conversion): Korean → English or Japanese (`오늘은` + `google에서`,
  `이력` + `rireki`) and Japanese → Korean (`rireki` + `를`, `kyouha` + `도시락`). The front part
  is committed mid-word (Japanese as kana, or the live candidate) and the rest keeps composing.
- Korean → other fires only when the whole token reads as broken Hangul, and for Japanese also
  not as Japanese on its own; Japanese → Korean only when the romaji has stray letters. Without
  those guards, ordinary Japanese phrases split (`chanwokoroshita` → `초무をころした`).
- Inside a URL or path (`hasURLMarker` on the run since the last Space/Tab/Return: `://`, `www.`,
  `~/`, `x@`…, never a lone `.` or `/`), segments go in as typed English before the engine or
  dictionary is asked, symbols stay half-width, and a switch there isn't learned. Where the run
  isn't known (a click, ⌘V, a new field) it is read from the text before the caret. `tools/eval_urls.py`.
- In a Strict app, a token of 3 keys or fewer kept English by the threshold wins over a Korean
  preview shown along the way (`gst` stays `gst`); longer words keep the preview's hysteresis.
- The keys that switch a word's reading are per app (`AppPolicy.switchKeys`; default right ⌥ tap
  and ⇧Esc). `InputController` turns a chosen tap, ⌥Space or ⇧Esc into `.cycle`, and only a chosen
  one; so too one the user recorded (#140: `SwitchKey.shortcut`, stored in the same list as `pauseKey`
  stores one; `SwitchKey.init(_:)` names ⌥Space and ⇧Esc; `AppPolicy.switches`, `KeyMapper.sessionKey`),
  on key down, so never held for guesses. Right ⌘ and ⌘ shortcuts come after ⌘ went down: there
  `commandPressed(switching:)` (`AppPolicy.commandSwitches`) puts the word in as the word just committed (a held
  one with its boundary; live conversion's kanji with `Committed.kanaFirst`), which the key then switches. In vim's normal mode a recorded shortcut is vim's. `ShortcutRecorder` (macOS)
  refuses the pause key (which can't be a switch key of any app either, `allSwitchKeys`), and the kana keys (⌃J, ⌃K, F6, F7: `typesKana`) where Japanese is used (`japaneseUsed`;
  turned on later, the recorded key still switches, and `KanaKeyNote` says so); `SystemShortcutNote` says when macOS uses the shortcut too (`CopySymbolicHotKeys`). An unchosen Esc or ⇧Esc commits and goes to the app. Esc still goes back to the kana in the
  candidate window and with live conversion. `AppPolicies.migrateSwitchKey` moves the
  `switchKey` of builds between 0.1.8 and 0.1.9 (settings.json, never released) into `"*"`; an
  entry's `escapeToApp` (0.1.8 and earlier) still applies until the entry names its own `switchKeys`.
  Keys typed on after a switch changed the word being typed learn that reading at once, for the keys
  it was picked on (so → 내, then on: so as Korean, `learnSwitchBeforeMore`), and the word they make
  isn't learned when it ends, unless a switch key changes it again.
- Words of the line can be fixed later (`Fixing`, `FixingTests`): `finalize` keeps each word that
  went in with a boundary in `recent` (20, cleared by Return and `activate`, kept across clicks and
  arrows, each checked against the field when used; text deleted or typed over drops the words from
  there, `forgetRecent`; a capital the app put on a word's first letter, macOS's automatic
  capitalization, is taken in when a switch key comes, `adoptAppCapitals`, the keys staying as typed;
  in Notes with that on, the first ⇧Esc on such a word never reaches the input method, the first of
  two, while a right ⌥ tap does, real keys, 2026-11-07). A `.cycle` (not Esc, often the app's) with the caret on one marks that word
  again (`Fixing.marked` words; the rest of the line, `trailing`, isn't touched), read the next way;
  the switch key cycles the clause, ←/→ resize it as in kanji conversion (the next words past a
  word's end, a cut inside one leaving the rest read on its own), ⇧←/⇧→ move its start inside the first word
  (`Fixing.lead`: the keys before it read as the word went in, and with a lead the rest too; only where those are the word's own start and end, `leadKeepsTheWord`, `cutKeepsTheWord`; only the marked text
  is drawn again, nothing in the field moves; never before the word the fix began on, since `growMark` goes
  forward only), Return on a cut settles the front,
  Esc and Delete revert to before anything was touched (the word being typed is typed again, `Fixing.typedKeys`;
  the word just committed goes back as it went in, `Committed.firstText`, in the flip window again,
  `Fixing.revert`), Space on a whole word read as Japanese converts it to kanji (`startConvertingFix`:
  the session's `conversion`, whose keys `handleFixing` takes while it is set, shown in the clause's place,
  `Fixing.kanji`; Return or a digit on the last clause confirms the fix), a mark the app didn't put there drops the fix untouched (`markLanded`), and
  anything else confirms with one insert over the marked text, then the rest of the line over itself
  so the caret ends where it was typing (`caretToLineEnd`; ⌘Z takes two); when the line ends with
  the fixed words, the last becomes `lastCommit`, so a switch key right after changes it as it does the
  word just committed (not a cut word). A word fixed in part (`Fixing.partOfWord`, `split`) leaves `recent`,
  its keys no longer giving its text, and the words after it stay there, moved. macOS text views mark and
  insert at the caret whatever range is named (the settings window's typing pane and Notes: real
  keys, 2026-10-28; marking with the caret elsewhere lost text in both), except an insert whose range
  starts or ends at the caret, and marked text with a range, which goes at the caret with that much
  replaced from there. So where `TextClient.marksFromCaret` (macOS), a caret elsewhere in the word is
  moved first: the rest of the word over itself, then the word replaced by the character before it,
  and the word marked at its start (Notes, real keys, 2026-10-29). The Claude app (Electron) then reports the
  marked range from the caret before the word was taken away, keeping that place while only its length follows,
  and can't read back the text under it, though the marked text is in its place (Chrome reports it right): a fix
  keeps the place first reported (`Fixing.reportedMark`, `markLanded`; real keys, 2026-11-09). → past the marked words
  (`growMark`) takes the marked text away (the caret at its start) and marks it again over the next
  word; inserts there right after the marked text went in landed at the caret instead (Notes, real
  keys, 2026-10-29). Only forward: the caret can't be put before text that stays after it, so a word
  ← gives back stays marked. The field's first word has no such character, and an empty insert never
  reaches a macOS text view (`TextClient.dropsEmptyInserts`; Notes kept the word and the marked text
  went in after it): there a zero-width space takes its place (`takeAway`, `Fixing.placeholder`,
  counted in `start` and `end`) and goes when the fix is in, reverted or dropped (`removePlaceholder`,
  an insert from it to the caret; Notes, real keys, 2026-10-30). Elsewhere (fcitx5) an empty insert
  takes the word away, a deletion, and the caret is at the field's start. Where the line's end isn't
  known (`readTrailing`), `switchInPlace` switches the word as the word just committed is (no mark;
  `Committed.inLine` updates its `recent` entry when the window closes). ⇧← on the word being typed,
  or ←/→ right after a switch key changed it, makes it a fix (`startFixingTyped`; `Key.shiftLeft`/
  `.shiftRight`, elsewhere ←/→). So does ←/→ right after a switch key changed the word just
  committed (`startFixingCommitted`: marked as it reads; not once a reading was picked from the list, by a digit or a click (`pickReading`): that closes the list, and they move the caret; its boundary too only where what is taken
  away must end at the caret, `marksFromCaret`, or a switch changes it, 3-set's symbol,
  `Fixing.lastBoundaryMarked`, as a boundary is marked anywhere in a fix; learned when the fix goes in,
  as a typed piece).
  Not in macOS text views (`TextClient.insertsRightAfterAnInsert`): an insert sent with the key
  right after the switch key's went in at the caret, and the mark with it (Notes, real keys,
  2026-10-30; the typing pane before), while after a caret move the app made (a click) the same
  marking landed. There the arrow waits, as `deferFixing`: the app takes the ←, putting the caret at
  the word's end, and `caretMoved` (which `InputController` calls after it) marks it there with
  `startFixing(asIs:cut:)`; the app's → at the line's end leaves the caret past the word, where
  `caretMoved` marks it whole (`startFixingCommitted(afterCaretMove:)`; with text after it the caret
  went into that text and no fix starts; the typing pane, real keys, 2026-11-03); any key before that only learns the switch. Windows' text service asks
  (`test`) before it sends a key, and an arrow with nothing typed went to the app untried: there
  `InputSession.takesArrow` keeps ←/→ right after the switch (Windows ARM VM, real keys, 2026-10-30). Making the switch key itself
  start a fix broke the learned capsule, Caps Lock and 3-set boundaries. Only through the field itself
  (`uncased`: Caps Lock's client would change the rest of the line). The strip, a vertical card since the readings list one under another (↓/↑ step through it without going round, `stepReadings`, as that many switch-key presses; `takesArrow`; fcitx5's list is `Vertical` too), lists the clause's readings
  (`clauseReadings`), numbered (`Readings.numbered`): a digit or a click picks one and goes on as Return does, as in the
  candidate window (a cut's front settles, else the fix is in). Digits and clicks share `pickReading`
  everywhere the strip shows: the word being typed is confirmed reading that way (`pickTyped`, as Return
  confirms it; numbered except on 3-set, whose digit keys are jamo), the word just committed switches
  (`pickCommitted`). Return in that list keeps the reading shown and closes it, never the app's newline
  (the word being typed confirmed so, `returnConfirmsOnly` or not; `takesArrow` keeps it on Windows). Windows and Linux number the readings too, where the digits pick (`UIState.Readings.numbered`). The strip shows only for a switch key: the caret
  merely coming to an unsure word lists nothing (an automatic list there, until 0.4.5, wasn't wanted).
  With nothing marked only `firstRect` gives a place, whose origin comes at the line's top through IMK
  (TextEdit and Notes, against `attributes(forCharacterIndex:)` for the same marked text, 2026-10-29),
  so `InputController.firstRect` moves it down by its height, for the caret's place (`PauseHUD`). fcitx5's preedit is always at the caret too, and deletions and
  commits around it go where they say, so the addon sends `TextContext.marksFromCaret` and is fixed
  as a macOS text view is; Windows' text service and the addon send the rest of the line after the
  caret (up to 4096 units), for the caret anywhere in the word and back at the line's end (`FakeDocument`'s
  `fcitx` and `sendsLine`, linux/tests). Not where a composition is only at the caret and can't be
  moved there (`TextClient.marksAnywhere`, `TextContext.marksAtCaret`: Windows floating).
- One slip of the fingers in a Korean word (#85, `SlipGuesser`, 2-set only): the keys with one
  slip undone (two neighbours swapped, a key extra or missing, Shift on a ㅃㅉㄸㄲㅆㅒㅖ key, the
  key next to it on QWERTY's seats) that compose to a word of the lists, by list, then how common.
  A switch key held half a second (`Key.guess`, `InputController.switchTapChanged`; `LongPressWave`, a red pen's wave under the word on macOS while it is held, where `canGuess`) lists them for
  the word just committed (the word being typed is confirmed first): `guesses`, kept in `guessing`
  while the keys of the candidate window pick one (`pickGuess` for clicks), Esc and Delete put the
  word back. Terminal takes those keys itself with nothing marked, and its caret catches up with an insert only
  after the key (`TextClient.keysOnlyWhileMarked`; real keys, 2026-11-05), so there the guess stays marked text
  while listed (the word being typed never goes in first) and goes in when one is kept. So too for the word being typed where the field can't read back marked text
  (`client.text(in:)` nil; Ghostty, real keys, 2026-11-05: caret always {0, 0}); a word already in can't be replaced there, so
  the list comes up empty. `cat`'s line editing erases
  a wide character as one cell, so a word replaced there, by a guess or a switch, looks broken though the line is right; a guess picked teaches nothing but forgets keys the dictionary remembers. With
  `fixSlips` (off by default) the first goes in at a Space or symbol where the keys can't be Korean
  as typed (stray jamo, an odd syllable `isOdd`, or Shift off on a final only: 햇어요, never 예요 → 에요)
  and nothing comes close, not mid-word after text already in (`slipFix`, `SlipGuesser.autoFix`;
  `fixedSlip` for the note; `tools/eval_slips.py`, zzunkie's, with `ARASO_FIX_SLIPS=1`).
  `Committed.keys` stay as typed, the guess in `guessed`, the fix in `fixedTo`: Delete right after
  undoes it (`undoFix`, the boundary kept), and a fix switched or deleted away from and left is
  learned when the window closes (`learnLeft`, as a correction from the other language), so it isn't
  made again; deleted into, nothing is learned. A fix left in place teaches nothing.
  On Windows and Linux `TapTracker.up` returns `.guess` for a switch key held past the tap's half
  second, `UIState.guesses` and `typoFixed` carry the list (`changed` in UTF-16 units) and the note,
  and a click comes back as `pickGuess`; `StripWindow::ShowGuesses`, and fcitx5's numbered list (the changed
  letters as an underline format, which its classic UI doesn't draw), show it. No wave there, and no hold on a 한/영 key of its own, which acts on key down; right Alt arriving as `VK_HANGUL` (Korean keyboard types, scan 0x38 extended, `IsRightAltHangul` in the text service) is `.rightAlt` and can be held.
- Return on an underlined word only confirms it (`returnConfirmsOnly`, on by default); off, the
  app gets the Return too, except after Japanese. A word only confirmed is the word just committed,
  with no boundary (the macOS ← after a switch then leaves the caret before its last character, where
  `caretMoved` fixes it from). Notes gives nothing for the empty range at the text's end, so
  `IMKClient.text(in:)` answers "" there (`input.length()`): the line's end is known.
- Vim reports its modes through `scripts/vim/araso.{lua,vim}` (`Araso --vim <mode> --app
  $__CFBundleIdentifier`, a distributed notification). `Runtime` hands it to the active controller,
  which takes it only if vim runs in its app (a signal without `--app`, only where Esc isn't a
  switch key). Outside insert mode every key passes straight through, and while
  vim reports, Esc is vim's whatever the app's policy says; nothing guesses the mode from keys.
- A masked password field that still reaches the input method (KakaoTalk's login, App Store's
  password sheet) gets its keys passed straight to the app, as when paused:
  `MaskedField.passesKeys` (asked by `InputController`) sees the frontmost app holding Secure Event Input
  (`kCGSSessionSecureInputPID`) and the field reporting no caret. The frontmost app, because App
  Store's sheet is a PassKit extension (the client) while App Store holds Secure Event Input.
  Asked to show marked text while handling a key, that field types the key itself (lowercase when
  ⇧ was already down) and drops whatever the input method inserts; deciding each key there lost
  letters (`PASSWORD` came out `pASSwrD`). A terminal with Secure Keyboard Entry reports its
  caret, so it isn't affected. LINE's login (Qt 6) never turns Secure Event Input on and answers IMK
  as its email field does, real text and caret included; only Accessibility tells them apart, so
  only where the user gave Araso Accessibility (never asked for): `AccessibleField` watches the
  active app's `AXFocusedUIElementChanged` and looks at each newly focused element on its own queue
  (`MaskedField.isSecure`: subrole `AXSecureTextField`, or Qt's role description of one, in every
  language of HIServices' `RoleDescriptions.loctable`). Never asked while a key is handled: the app
  waits for the key's answer and can't answer Accessibility (LINE timed out on every key, real keys,
  2026-11-25). Qt's one view per window brings no `activate` between the fields, so the first
  masked key starts a new context with no client (`commitForNewContext(client: nil)`; Qt put away
  the marked text itself).
- A terminal waiting for a password (sudo, ssh) gets the keys passed straight too, though nothing
  tells the input method so where the terminal doesn't turn Secure Event Input on (Orca, Claude's):
  `PasswordPrompt.isWaiting` (asked by `InputController` after `MaskedField`, every key, 1–2 ms)
  sees one of the user's `/dev/ttys*` reading a line with echo off (ICANON on, ECHO off; vim is
  raw) that someone types in (`typedIn`, KERN_PROC_TTY): one of the processes whose controlling
  terminal it is (none: a pty only written to, WebDriverAgent's under xcodebuild, sat in that mode
  for hours, #83) was started by a process with no terminal (a terminal app or its pty host, tmux's
  server) or lost its parent; not a pty a shell made (`zpty`, `script`, `expect`), zsh's `zpty` for
  pure's async worker reading lines with echo off while it runs `git fetch`, #135; a `sudo` under
  `script` is missed. `PasswordPromptTests` and the typing test's `typer.swift` start their session
  through perl without a terminal, so they hold in a terminal too. It can't tell which tab has focus, so another tab's prompt passes keys in every app until
  it ends; ssh's far side isn't seen (the local tty is raw). The prompt can start mid-word, with
  focus unchanged: its first key commits what was being typed (`passingPassword`), else the
  app's insert replaced the underlined word, and starts a new context; a switch tap does nothing
  meanwhile. The start and end are logged at info.
- Caps Lock doesn't change what a word reads as: `InputController` hands letters over in the case
  Shift alone gives (macOS types capitals with Caps Lock, Shift or not), `handle(_:client:capsLock:)`
  notes it per word (`capsWord`; a toggle inside a word commits what came before), and every client
  the session writes to goes through `cased`, so English goes in in capitals (`CapsLockClient`).
  Keys that are loose jamo throughout, two or more, are English in such a word (the capitals that
  made RST English are gone, and rst reads as chat jamo), the same while typing and at Space; a
  word with a syllable in it (안녕ㄱ) or one jamo reads as without Caps Lock. English the engine
  chose by a hair over Korean gets that certainty too, not over Japanese (hon stays ほん), and a
  word the dictionary remembers keeps its language. `CapsLockTests`; `ARASO_CAPS_LOCK=1` for
  `araso-cli --type`.
- The pause key (`Settings.pauseKey`: a right modifier tap, by default ⌘, read from flagsChanged, or a
  shortcut caught in keyDown, both in `InputController`) pauses the session until it is pressed again,
  `activate`, or a settings change (a fresh session). The menu icon can't change, so `PauseHUD`
  shows a white A under the caret for a moment, struck through on gray when paused (drawn at
  runtime: the joined mark doesn't read at this size), for the menu's toggle too. It copies the system's input source
  indicator, measured on screen: size, gap, and the accent color's components taken as Display P3.
- After a word ends with Space or punctuation, only the word is inserted and `handle` returns
  false, so the app types the key itself, as the system Korean IME does. Inserting "word + space"
  left a stray character in Ghostty. Test harnesses must insert the passed-on key themselves.
- In an app set to `holdSpace` (per app only: the Apps pane offers no default for it, since in `"*"`
  it would turn off text replacements everywhere), Space and ASCII symbols (not digits) don't
  commit: the word stays composed with `heldBoundary` set and is shown with that character
  (`show`), rendered as the whole word's decision (`pinned`) so what's underlined is what will go
  in. It is still the word being typed: a switch key cycles it (the symbol stays as typed, never
  `。`), Delete only clears `heldBoundary`, and Space on it once switched to Japanese converts when
  the boundary is a space and commits when it is a symbol. One boundary only: the next letter,
  Return, a second symbol or Space, a digit, Tab, a shortcut or a focus change commits the word and
  its boundary in one `insertText`. Ghostty sends text committed on a letter key as text and
  encodes nothing for a key the IME consumed while composing, which is what makes this work there;
  it reports its mouse selection as the caret, so the post-commit flip window can't.
- ⌘ going down (`commandPressed`, from flagsChanged) commits the word being typed, in every app,
  with or without a boundary (a held word goes in with its boundary), and resets the run as a
  shortcut does: Ghostty acts on ⌘V and ⌘⌫ itself without showing the input method the key, so the
  paste replaced the underlined word and its ⌘⌫ (a line delete there) skipped that word for the text
  before it (the underlined word wasn't text to it yet). With nothing being typed a ⌘ changes
  nothing. The cost is that a ⌘ let go mid-word starts a new word with the next letters
  (`CommandWhileComposingTests`). The strip is synced after it only when a word went in (it returns
  whether one did), since a conversion's candidates go in with the word; a ⌘ that changed nothing
  would start the learned capsule over. On Windows and Linux `ServiceRuntime` passes `heldWordOnly:
  true`: Ctrl+V does reach the text service (or the fcitx5 addon) as a key (`.other` commits first),
  so only a held word goes in, and a Ctrl let go on its own or AltGr's virtual left Ctrl doesn't
  split the word. A Hyper key (⌃⌥⇧⌘ at once), which the switch and pause taps ignore, counts as ⌘
  here.

**Windows** (docs/windows-port.md): `ArasoService` (Swift, portable, tested on macOS too) is
what InputMethodKit and `Runtime` are here: a session per text service over a snapshot of the field
(`SnapshotClient`), Windows keys (`KeyMapper`: Ctrl plays ⌘), the menu, the settings files.
`ArasoBridge` exposes it to C. `windows/tip` is the TSF text service (C++, in every app),
`windows/host` the host it talks to over a named pipe (`ArasoHost.exe`: candidate window, settings
window, updates; the pipe is open to sandboxed apps, so `PipeGate.cpp` lets through only the requests
the text service sends, for its own client: add a new one there), `windows/installer` the Inno Setup script. `.github/workflows/windows.yml` builds,
tests and packs it on `windows-latest`; nothing Windows-only can be run on a Mac. A change to
`InputSession` reaches Windows too: check `swift test --filter ServiceTests`.

**Linux** (docs/linux-port.md): a fcitx5 addon (`linux/addon`, C++) that loads `ArasoBridge`
(`libArasoBridge.so`) into the fcitx5 daemon, which serves every app as Araso's one process does
on macOS: no host process and no pipe, the same JSON requests. `Document` turns fcitx5's
surrounding text plus the client-side preedit into the field `SnapshotClient` reads, and the
session's edits back into `deleteSurroundingText`, commits and preedit; `Keys` maps evdev codes
(PC scan codes) to the `WindowsKey` `KeyMapper` reads (`Configuration.platform` `linux`: Super for
⌃, the `Araso-linux-<arch>.tar.gz` asset, `Linux.strings`). `araso-settings` (Qt 6) is the
settings window and the CLI for `--vim` and `--check-update`; the addon listens on
`$XDG_RUNTIME_DIR/araso/ime`, and turns on fcitx5's Active By Default the first time it starts (else
every field starts in the keyboard layout until Ctrl+Space). `linux/tests` type through a fcitx5 `Instance` (ctest);
`.github/workflows/linux.yml` builds on Ubuntu 22.04 and types for real; a change to
`InputSession` reaches Linux too.

**`Runtime`** (`Sources/Araso`) is a process-wide singleton holding settings, engine and
converter, plus a `generation` counter. Controllers swap in a fresh session when the generation
changes, so a settings change applies without a restart.

**Settings window.** It is a separate process, `Araso --settings <tab>`, because the IME is
`LSBackgroundOnly`. It edits the JSON files in `~/Library/Application Support/Araso/` and posts
the distributed notification `com.nyttastudio.inputmethod.Araso.settingsChanged`; the IME reloads
on it. About's Uninstall… (`Uninstaller.swift`, shown only in a copy under an Input Methods folder)
deletes both installed copies and the pkg receipt, so testing it uninstalls the real input method:
run `scripts/install.sh` again afterwards.
- `Araso Settings.app` (`Sources/ArasoSettings`, `Resources/Settings`; "Araso 설정" in Korean) opens it
  from an Applications folder, also before Araso is an input source (#137; `AddSourceCard` then says how
  to add it): it starts the installed copy with `--settings`, or brings the open window forward, and
  quits. It can't be an alias of Araso.app, which without arguments starts a second IMKServer, and its
  bundle identifier (`com.nyttastudio.Araso.Settings`) must stay another than the input method's, which
  `Registration.forgetOtherCopies` unregisters. `build-app.sh` puts it in `Araso.app/Contents/Helpers`
  (signed before the app around it; its icon is `Araso --write-icon`), and the install paths copy it from
  there: the pkg's postinstall into `/Applications`, get.sh and install.sh into `~/Applications`. So the
  pkg's receipt doesn't list it: `Uninstaller`, and the cask's `uninstall delete:`, name it.
- The Dictionary tab (`DictionaryPane.swift`, tab id `learning`) takes keys in `KeyCaptureView`, an
  NSView that isn't a text view, so no input method sees them. To look at a change, run
  `build/Araso.app/Contents/MacOS/Araso --settings learning` with `ARASO_SUPPORT_DIR`
  set to a scratch folder (never `open` it), then `lsregister -u build/Araso.app`. A
  `.fixedSize(horizontal: false, vertical: true)` text above its `List` left the whole window blank.

**Per-app policy** (`AppPolicy.swift`): in `apps.json`, `"*"` is the user's default and an app
entry names only the keys that differ; a key ending in `.` matches as a prefix. There is no
built-in app list, so add an entry only when the user asks for one.
- `japanese` (an app's entry only; nil follows `Settings.japanese`) turns Japanese on or off in one
  app. The engine is shared, so it has the Japanese model whenever Japanese is on in the settings or
  some app turns it on (`AppPolicies.turnsJapaneseOn`, `Runtime`/`ServiceRuntime.japaneseLoaded`);
  where it is off, `InputSession.japaneseEnabled` (picked again on `activate`) asks it with
  `DecisionContext.japanese` false, which `HeuristicEngine`, `SplittingEngine` and
  `DictionaryEngine.withParticle` read as no Japanese model, and hands out no converter.
  `AppJapaneseTests`.
- `korean` is the same for Korean (nil follows `Settings.korean`, on by default): off, `InputSession.koreanEnabled`
  passes `DecisionContext.korean` false, so no Korean score, split, dictionary entry or reading of the
  switch key, and the session skips what makes Hangul itself (mid-word splits, slips, shortcuts, 3-set's
  digit and symbol keys through `typesSebeolsik`). The model stays loaded. A new Korean path has to ask it
  too. English has no switch: it is the keys as typed, what everything falls back to. `KoreanOffTests`;
  `ARASO_KOREAN=0` for `araso-cli --decide` and `--type`.

**Resources.** Data files are found by `Resources.swift`: `Contents/Resources` in the app, the
source tree in development. SPM resource bundles are avoided on purpose, because they'd sit outside
the signed `Contents`. `build-app.sh` copies each data file explicitly, so a new file under
`Sources/ArasoCore/Data` has to be added there too.

**Menu icon.** The system reads it from `Araso.tiff` (drawn by `scripts/make-icon.swift`),
and it's fixed: the bundle is signed (Developer ID for releases), so nothing inside it may change at
runtime.

## Conventions and pitfalls

- **Logging:** never log typed text. The input logger records the key kind and app only.
- **Layouts** (`LatinLayout`, docs/keyboard-layouts.md): keys are the English layout's letters
  (`settings.json`'s `latinLayout`: qwerty, colemak, colemakDH); English and romaji read them as
  they are, and `DubeolsikLayout` turns each into its QWERTY seat before 2-set looks it up, so
  Korean reads keys only there. With a layout other than QWERTY, `InputController` takes the letter
  from the key code. Tests switch layouts with `LatinLayout.$override.withValue`, the CLI with
  `ARASO_LAYOUT`; `tools/layout_eval.py` rewrites eval.tsv's Korean rows for a layout.
  Korean 3-set final and 390 (`KoreanLayout`, `koreanLayout`: dubeolsik, sebeolsikFinal, sebeolsik390) answer through
  `HangulComposer.compose(keys:)` and `DubeolsikLayout`'s statics, so callers don't branch; its
  digit and symbol keys arrive as printable and `KoreanLayout.continuesWord` (asked by
  `InputSession`) keeps them in the word where the jamo fits. `ARASO_KOREAN_LAYOUT` for the CLI.
  Romaji may have its own layout (`japaneseLayout`, `LatinLayout.romaji`): `RomajiComposer.compose`
  reads keys through it (`romajiKeys`); `ARASO_JAPANESE_LAYOUT` for the CLI. `norwegian` (Norsk) is
  QWERTY with ø æ å on the ; ' [ keys (`qwertyRows` has the [ and ' seats for it; the other layouts
  type them as themselves); the symbols displaced are typed with ⌥ on the same key
  (`displacedSymbol`, `InputController`), and romaji doesn't offer it (`romajiChoices`).
- **Norwegian** (`Settings.latinLanguages`, `LatinLanguage`; issue #32): a language, not a layout.
  `EnglishModel.languages` picks `EnglishModel.shared`: `english` (the model as it always was) or
  `norwegianModel`, which adds `Data/norwegian_words.txt` (58k bokmål words by subtitle frequency,
  level 10–50; `tools/build_norwegian_words.py` trims the list's tail, keeps three-letter words only
  among the first 15,000, three-letter words that are one Hangul syllable on 2-set (ens = 둔,
  dna = 움) only at level 10, and one- and two-letter words from a hand-picked list, en at level 20
  so that 두 alone stays Korean) to the levels, æ ø å
  as letters and the inflections en/et/ene of a Norwegian stem that is not English too (te/de are left to romaji). The English n-grams are
  untouched: only a listed Norwegian word, or one with æ ø å, also scores by n-grams trained on the
  Norwegian words, and the better score counts. So a stranger to both lists (nn, rt, kitte, googlede)
  decides exactly as with Norwegian off, and `NorwegianTests.unlistedWordsScoreAsEnglish` checks it.
  Decisions with Japanese on too: segmentation inside a romaji phrase knows English only
  (`EnglishModel.base`, which `HeuristicEngine` and `InputSession` hand to `JapaneseSegmenter`), and
  a listed Norwegian word that is also clean romaji (redde, matte) is Norwegian as a whole, the kana
  one switch key away. `EnglishModel.isLatinLetter` follows the model in use, so off, æ ø å aren't
  letters anywhere. Both `Runtime` and `ServiceRuntime` set `languages` and rebuild the engine when
  the list changes; the Windows and Linux settings windows write the list (`latinLanguages`). CLI:
  `ARASO_LATIN_LANGUAGES=english,norwegian` or `ARASO_NORWEGIAN=1`. Checks, with Norwegian on and
  off: `swift test --filter NorwegianTests`, the "New split or heuristic rules" runs below (eval.tsv
  with Japanese on, en_50k, `eval_text.py`, `eval_particles.py`), and
  `printf 'googlede\nkitte\nnn\nrt\n' | ARASO_LAYOUT=norwegian ARASO_NORWEGIAN=1 swift run araso-cli --type --japanese`.
- **UI strings:** they go through `L("English key")`, with Korean in
  `Resources/ko.lproj/Localizable.strings`. The input source's name comes from
  `Resources/*.lproj/InfoPlist.strings`.
- **New split or heuristic rules:** check them for wrong splits, not just the target case.
  - Run every keys row of `tools/data/eval.tsv` (English, Korean, Japanese) through an
    `InputSession` with Japanese on, and count Hangul next to kana.
  - For English, also run `tools/data/en_50k.txt` through `araso-cli -v`.
  - For a remembered word + particle (`DictionaryEngine.withParticle`), `DictionarySplitCheckTests`
    fills the dictionary with every eval.tsv word, and with en_50k's top 20k as English, and
    requires no eval.tsv row to split (skipped without tools/data; `ARASO_TOOLS_DATA=<main
    checkout>/tools/data` from a worktree).
  - For a split or a bias on real prose, `tools/eval_text.py` runs this repository's Korean documents
    (README.md, CONTRIBUTING.md, docs/url-run.md, docs/user-dictionary.md, .github/release-notes.md)
    with the previous word's language from the text; `--list` prints the misses. For a front that is a
    name, also run `tools/data/en_50k.txt` with the first letter capitalized, after nothing, Korean and
    English, and diff the decisions. `araso-cli --split` prints `ParticleSplitter.scored`'s detail.
  - For English + particle, `tools/eval_particles.py` types word × particle through a session
    (`araso-cli --type`) and reports accuracy per kind, plus words that must stay English.
  - For a word its neighbors decide (typed on after Hangul, a line's first word, numbers with units),
    `tools/eval_neighbors.py` counts wrong ones, and the English that must stay beside them;
    `NeighborTests` holds the open cases as known issues.
  - The CLI only shows the engine's decision, so also test through a session: an earlier split
    looked right in the CLI but never reached real typing.
- **Install refreshes:** after a reinstall, the input menu keeps its old list until
  `TextInputMenuAgent` restarts, and the switch indicator by the caret keeps the icon it read
  first until `CursorUIViewService` and `TextInputSwitcher` do (they ignore SIGTERM, so the install
  paths SIGKILL them). A fresh process can still take 10–30 s to see the source as enabled, hence
  `enable-input-source.swift --check` with retries.
- **Releases** are signed with the Developer ID and notarized, the app and the pkg alike; run
  `release.sh` with `ARASO_APP_SIGN="Developer ID Application: Dongbin Lee (2UZ65T3U82)"`,
  `ARASO_PKG_SIGN="Developer ID Installer: Dongbin Lee (2UZ65T3U82)"` and
  `ARASO_NOTARY_PROFILE=seamtype` (this keychain's profile kept its old name), or the assets come
  out ad hoc and unsigned. Upload `Araso.pkg` (the website's download button) and `Araso.zip`
  (`scripts/get.sh`) under those names for `releases/latest/download/`, plus the versioned copies;
  nothing under the earlier names (see Earlier names below).
  The Windows workflow (`windows.yml`) adds `Araso-Setup.exe` and `Araso-Setup-<version>.exe` to
  the same draft on the tag once the repository variable `ARASO_WINDOWS_RELEASE` is `true` (signed
  when `WINDOWS_SIGN_PFX` is set; see the workflow's header). Until then a Windows beta is its own
  GitHub pre-release (`windows-beta-<n>`, the installer from a CI run's `Araso-Setup` artifact),
  which `releases/latest` (the macOS update check, get.sh, the website) never returns.
  The Linux workflow (`linux.yml`) adds `Araso-linux-x86_64.tar.gz` and `Araso-linux-aarch64.tar.gz`
  (what the Linux update check asks for) and their versioned copies the same way, once the
  repository variable `ARASO_LINUX_RELEASE` is `true`.
  Homebrew (`brew install --cask nyttastudio/tap/araso`) installs the versioned pkg through the cask in
  nyttastudio/homebrew-tap, whose own workflow follows the latest published release every three hours (or
  run its Bump workflow by hand), so nothing here pushes to it. Its `uninstall` deletes the app, also on
  `brew reinstall` and `upgrade --greedy`: in a Tart VM the source stayed enabled and Araso started again
  (2026-12-15), though not tried with a source added by hand in System Settings.
  A change to the pkg's identifier, asset name or install folder has to be made in the cask too.
  To release, run the Release workflow from the Actions tab with the new version
  (`gh workflow run release.yml -f version=0.1.11`): its `bump` job sets the version in
  `Resources/Info.plist` (and the build number one up), runs the tests and pushes that commit to
  main with a `v<version>` tag, as the release GitHub App (`RELEASE_APP_ID`/`RELEASE_APP_PRIVATE_KEY`,
  a bypass actor of the main and release tags rulesets). The tag, also when an admin
  pushes one that matches `Info.plist`, runs `.github/workflows/release.yml`'s `release` job, which
  does the same with the certificates and notary credentials from the repo secrets and leaves
  a draft release with the four assets and `.github/release-notes.md` as its notes; fill them in
  and publish it by hand.
- **Versions** go up in the last place (0.1.16 → 0.1.17), features included. 0.2.0 when a user has
  to redo or relearn something: a settings or learning file older versions can't read, a changed
  default (switch keys, Return), a change in what's supported or how it installs, or a finished
  set of features worth announcing together (the dictionary once its own text entries type).
- **Release notes** are in Korean, and About shows their first section in the app
  (`Release.changes`, `Release.headline`), so write them to these rules:
  - `## 바뀐 것` first, as a list of `- **제목**: 설명`, then the fixed `## 설치·업데이트` text
    from the template. About shows each bold lead as a title and the rest under it.
  - 제목: a short noun phrase, about 10 characters, no period (`입력 중 지우기`, `텍스트 대치`).
  - 설명: About cuts it at two lines (about 70–80 Korean characters), so the first sentence says
    what changed; examples, exceptions and setting keys come after it.
  - What a user notices, not how it was built; a fix says what works now. 3–5 items, biggest first.
  `ARASO_ZIP=build/release/Araso.zip sh scripts/get.sh` tries the zip locally (get.sh runs
  nothing from a zip whose app isn't Developer ID signed by team 2UZ65T3U82 and notarized; an ad hoc
  build needs `ARASO_UNSIGNED=1`). The pkg installs
  into `/Library/Input Methods` and is not relocatable. Its payload lands in
  `/Library/Application Support/Araso/Install` and the postinstall rsyncs it into the existing
  bundle (see Ad hoc builds for what the -50 it was meant to avoid really is). Then the postinstall runs
  `lsregister -f` and `Araso --register` as the logged-in user, until `Araso --registered`
  sees the source (users have no Swift toolchain, so registration can't use the scripts).
  `release.sh` signs the app with the hardened runtime even ad hoc (it has `build-app.sh` sign
  ad hoc too unless `ARASO_APP_SIGN` is set, not with a keychain identity), and `build-app.sh` runs the
  self-test under Rosetta too for a universal build.
- **Reinstalling** (the pattern of vChewing's installer): put the new bundle in place first, then
  stop Araso (SIGTERM, wait, SIGKILL, wait); stopping it earlier only lets macOS start the old
  code again. Then the new copy's `--register` (`Registration.swift`) unregisters other copies from
  LaunchServices and registers/enables the source only if macOS doesn't list/enable it yet.
  Don't kill `imklaunchagent` (every app that was typing loses all input methods until it
  restarts), and don't start Araso yourself (`open`): apps that held the old process report its
  endpoint invalid and the new one's endpoint is dropped with it, so keys go nowhere.
  `--uninstall [--delete-data]` runs `Uninstaller` for the scripts. The pkg's postinstall also
  removes the console user's `~/Library/Input Methods` copy; its Customize pane offers a clean
  reinstall (`scripts/Distribution.xml`, the payload-free `scripts/pkg-reset` package).
- **Updates** (`Updater.swift`, `Release.swift`): the IME checks GitHub's latest release once a day
  (and the settings window on open and on Check Now); the result is shared through the bundle's
  user defaults. Install downloads `Araso.pkg`, requires `pkgutil --check-signature` to show
  the Developer ID Installer of team 2UZ65T3U82 and notarization, then opens it in Installer. So
  a release must keep the `Araso.pkg` asset name and a `v<version>` tag. The repository is
  nyttastudio/araso; installed copies ask the names it had (aimdevlee/seamtype up to 0.1.19,
  nyttastudio/seamtype in 0.2.0; it was also nyttastudio/legato for a day), which GitHub redirects:
  never create a repository under any of them. About lists the items of
  the notes' first `## ` section as what changed (see Release notes).
  To try an update before publishing (drafts aren't visible to it), point the check at a file in
  GitHub's format: `defaults write com.nyttastudio.inputmethod.Araso updateFeed file:///…/latest.json`
  (its `browser_download_url` may be a file URL to a signed pkg); `defaults delete … updateFeed` after.
- **Ad hoc builds don't start again after a reinstall.** launchd runs the input method as a job
  named after the inodes of the bundle and of `Contents/MacOS/Araso`, and every reinstall (a
  swapped folder, rsync, even the same bytes copied to a new file) gives the executable a new one.
  A copy signed with an identity then starts again by itself (in 2–3 s, or about a minute after
  the kill); an ad hoc one gets `LaunchInputMethod() Error, status=-50` from imklaunchagent and stays
  down until the source is re-added in System Settings (− then +) or the user logs out.
  `lsregister -f`, `TISRegisterInputSource`, `LSRegisterURL`, disabling and enabling the source and
  a LaunchServices check-in don't bring it back (all tried, 2026-10-19). Any identity works:
  Developer ID (the pkg updates fine), and an Apple Development certificate of another, free team
  too, without notarization. So `build-app.sh` signs with `ARASO_APP_SIGN`, else the keychain's
  Apple Development, else its Developer ID Application identity, and only then ad hoc;
  `install.sh` says to re-add the source (and opens the pane) when it replaced a copy with an ad
  hoc one. A single -50 line isn't proof by itself: it shows up while Araso runs too; no
  process and keys not reaching it are. To check, have a text field ask for it (the typing test),
  not just an input source switch, and wait past the minute.
- **One install method while developing:** `scripts/install.sh` (`~/Library`) or a signed
  pkg (`/Library`), not both. After trying a pkg, run its copy's `--uninstall` before going back to
  `install.sh`; without a terminal `install.sh` refuses to install while the pkg's copy is there
  (two copies are one input method twice). Never install an ad-hoc pkg (`release.sh` without
  `ARASO_APP_SIGN`): Gatekeeper rejects a copy the installer put down, so it is selectable but
  never starts. A move between the two folders, or an uninstall, drops the input source; re-add it
  in System Settings (− then +) or log out.
- **Earlier names:** Araso was Seamtype (`com.aimdevlee.inputmethod.Seamtype`) until 0.2.0 and
  Legato (`com.nyttastudio.inputmethod.Legato`) in 0.2.0. Each bundle identifier is another input
  method to macOS, and no installer may turn a new one on: the user adds Araso once (the pkg's
  postinstall opens Keyboard settings; if it isn't listed or has no name, a restart, not a logout).
  `Predecessor.all` (ArasoCore, newest first) names what an update cleans up: the pkg's postinstall,
  get.sh and install.sh remove both copies of each (after registering Araso), forget their receipts
  and stop their processes; `Registration` selects Araso when one of them was the input source in
  use; `Uninstaller` removes leftovers of any; `SupportDirectory` moves the newest of
  `Application Support/Legato` and `/Seamtype` to `Araso` on the first read, in the app only (not in
  tests, the CLI or `--selftest`). Releases stopped uploading `Legato.*` and `Seamtype.*` after 0.4.0,
  so those versions' update check and get.sh, which look for their own names, find nothing newer:
  their users install `Araso.pkg` by hand. Old `seamtype.*`/`legato.*` vim scripts find no app and do
  nothing.
- **Stale registrations:** extra copies of the app registered with LaunchServices (`build/`,
  the old `AutoIME.app`) can make macOS launch the wrong one. `build-app.sh` unregisters its copy.
