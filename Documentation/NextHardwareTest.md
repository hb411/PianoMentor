# Next hardware test (after build 70)

Build 70 was confirmed working on the owner's Disklavier and is retained at development/build70-stable (01a5a0feb1631b7d3c3b96602f4fe5e1c615b0d9). This test keeps the 101-piece private beta repertoire and saved imports. Public distribution is a separate release gate: no bundled music.

## Pedal quality
The audit of the 101 bundled files found 26 with CC64 press messages, 25 with both press and release messages, and 75 without presses. A press/release count alone does not establish musical completeness or even an effective press followed by release on the correct channel. The production quality assessment checks this and track endings; complete composition/movement must still be verified against the source. Liszt Liebestraum No. 3 has 110 press and 110 release messages in the current test collection.

Potential replacement: Bernd Krueger's Clair de Lune. Research-only dataset copy (cheriell/ClassicalPianoMIDI-dataset, midis/Debussy/deb_clai.mid) has 163 CC64 presses and 164 releases on channel 1. It is not redistributed. Piano.Center identifies a separately offered version as Krueger's CC BY-SA 3.0 performance: https://piano.center/midi/clair-de-lune-suite-bergamasque-no-3 . Its exact file bytes have not been compared. Verify its actual MIDI content, full movement, license and mechanical playback before accepting it as a replacement. Prioritize equivalent full performances for Satie and the remaining Debussy and Liszt works. Keep existing versions until verified.

## Test checklist
- Start in Music Library; confirm Browse shows preferred original-sustain performances first, secondary choices separately, and the original-sustain-only filter. Search for Liebestraum; check its pedal indicator and actual acoustic damper pedal.
- Confirm existing imported files, five repertoire slots, duration, remaining time and piano volume still work.
- Try a piece with no pedal data. Confirm the warning and optional estimated sustain; real original pedal events must remain unchanged.
- Stop playback and open the new question-mark Quick Tour. Test Read aloud, Stop narration, chapter changes, and Open Music Library / Practice / Settings. The narrated guide is not a recorded demonstration video.
- Open Disklavier live monitor. Enter the local Yamaha address, connect, and load the native song catalogue. With the correct MIDI input source selected, run a physical-key test, then native playback test. Compare note attacks and CC64. Repeat with Keyboard Out and Ensemble Out separately (and a supported DIN MIDI route if available). Report results; API song playback does not prove note transmission.
- The final narrated video should use footage of the verified iPad and acoustic piano, with screenshots, captions and voiceover. Do not promise native note display until observed.

Local integration validated YAML and embedded shell script syntax; iOS compilation and the physical piano test remain necessary. The source test suites run in Codemagic.
