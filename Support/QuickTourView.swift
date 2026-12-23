import SwiftUI
import AVFoundation

/// An optional spoken guide to the existing controls. Never starts MIDI playback.
struct QuickTourView: View {
    enum Destination {
        case settings, freePlay, library, practice, chords, scales
    }
    private struct Chapter {
        let title: String
        let symbol: String
        let steps: [String]
        let destination: Destination
        let action: String
    }
    private static let chapters: [Chapter] = [
        Chapter(title: "Connect your piano", symbol: "pianokeys", steps: [
            "Connect a compatible MIDI piano or keyboard to your device. In Settings, check the detected MIDI connection and choose the correct output if needed.",
            "Play a physical key in Free Play. The matching note and key should appear.",
            "Choose Internal audio to hear the app itself, or turn it off to play through your connected instrument."
        ], destination: .settings, action: "Open Settings"),
        Chapter(title: "Build your music library", symbol: "music.note.list", steps: [
            "In Music Library, use Download MIDI Music, Import MIDI files, or Import entire folder. You can also link a download folder.",
            "Open Browse music library to search by title or composer. Prefer original sustain lists structurally complete MIDI files with original pedal presses and releases first. Other files are available separately.",
            "Tap plus to keep up to five pieces in your current repertoire. Removing a piece from this list does not delete the file. Tap the title to open it."
        ], destination: .library, action: "Open Music Library"),
        Chapter(title: "Listen and follow the score", symbol: "play.circle", steps: [
            "Select a piece and tap Play. Follow the moving line, highlighted keys, and elapsed and remaining time. Tap Pause to stop, or use the return button to start again.",
            "Adjust Tempo to change speed. Piano volume scales the strength of new MIDI note attacks; quiet settings may not sound on every acoustic piano.",
            "Preserve the original sustain pedal where present. If a file has no sustain commands, optional estimated sustain is available in Playback settings."
        ], destination: .library, action: "Open Music Library"),
        Chapter(title: "Learn at your own pace", symbol: "hand.tap", steps: [
            "Choose a piece and tap Wait for Me. Play each highlighted note or chord before the score advances. End guide returns you to normal playback.",
            "In Practice, choose left hand, right hand, or both. Turn on hand colors or suggested fingers. These suggestions are inferred from the MIDI and may not match the edition.",
            "Use the metronome and one-bar count-in to practise with a steady beat."
        ], destination: .practice, action: "Open Practice"),
        Chapter(title: "Repeat and transpose", symbol: "repeat", steps: [
            "Pause and drag the score to the start of your passage, then tap A. Move to the end and tap B. Enable repeat to practise the passage repeatedly.",
            "Use progressive tempo to increase the speed after each complete repeat, up to your chosen target.",
            "Use Transpose to practise in another key. Return to Original key whenever you want. The original MIDI file is retained."
        ], destination: .practice, action: "Open Practice"),
        Chapter(title: "Explore chords and scales", symbol: "music.quarternote.3", steps: [
            "Use Free Play to see the notes you play on the keyboard and staff.",
            "Open Chords to explore chord shapes, or Scales to practise selected scales. Adjust keyboard range and score zoom for a comfortable view."
        ], destination: .chords, action: "Open Chords"),
        Chapter(title: "Record your own playing", symbol: "record.circle", steps: [
            "In Music Library, open Advanced settings. Choose the correct input source and tap Record incoming performance.",
            "Play your connected keyboard. Tap Save incoming performance to keep the notes and transmitted pedal events as a MIDI file in your library.",
            "Only MIDI events actually received from your instrument can be recorded."
        ], destination: .library, action: "Open Music Library"),
        Chapter(title: "Disklavier built-in songs", symbol: "pianokeys", steps: [
            "In Music Library, choose Browse Yamaha built-in songs. Enter your piano's local network address, connect, and select a title. The song opens in the main player.",
            "Tap Play from start to hear the Yamaha performance. The staff and keys show actual incoming MIDI notes; the player also shows the piano's reported time.",
            "If the piano sends no note attacks, open the Disklavier live monitor to compare the physical keys and native playback. A full scrolling score requires an accessible MIDI file. Return to your imported MIDI library for full practice features."
        ], destination: .library, action: "Open Music Library")
    ]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var chapterIndex = 0
    @State private var speaker = AVSpeechSynthesizer()
    let onExplore: (Destination) -> Void

    private var chapter: Chapter { Self.chapters[chapterIndex] }
    private func stopNarration() { speaker.stopSpeaking(at: .immediate) }
    private func readAloud() {
        stopNarration()
        speaker.usesApplicationAudioSession = false
        let speech = AVSpeechUtterance(string: ([chapter.title] + chapter.steps).joined(separator: ". "))
        speech.voice = AVSpeechSynthesisVoice(language: "en-US")
        speech.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        speaker.speak(speech)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Chapter", selection: $chapterIndex) {
                        ForEach(Self.chapters.indices, id: \.self) { index in
                            Text(Self.chapters[index].title).tag(index)
                        }
                    }.pickerStyle(.menu)
                    Label(chapter.title, systemImage: chapter.symbol)
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(Array(chapter.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1).").font(.body.bold()).foregroundStyle(.secondary)
                            Text(step).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Button(action: readAloud) { Label("Read aloud", systemImage: "speaker.wave.2") }.buttonStyle(.borderedProminent)
                            Button(action: stopNarration) { Label("Stop narration", systemImage: "stop.fill") }.buttonStyle(.bordered)
                        }
                        VStack(alignment: .leading) {
                            Button(action: readAloud) { Label("Read aloud", systemImage: "speaker.wave.2") }.buttonStyle(.borderedProminent)
                            Button(action: stopNarration) { Label("Stop narration", systemImage: "stop.fill") }.buttonStyle(.bordered)
                        }
                    }
                    Button {
                        stopNarration()
                        onExplore(chapter.destination)
                        dismiss()
                    } label: { Label(chapter.action, systemImage: "arrow.right.circle").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    HStack {
                        Button("Previous") { chapterIndex -= 1 }.disabled(chapterIndex == 0)
                        Spacer()
                        Text("\(chapterIndex + 1) / \(Self.chapters.count)").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("Next") { chapterIndex += 1 }.disabled(chapterIndex == Self.chapters.count - 1)
                    }.buttonStyle(.bordered)
                }.padding(24).frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Quick tour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: chapterIndex) { _, _ in stopNarration() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { stopNarration() } }
        .onDisappear { stopNarration() }
    }
}
