import SwiftUI
import CoreMIDI

/// A native-song selection uses network transport and passive CoreMIDI input;
/// it is deliberately not treated as an imported MIDI file.
struct ENSPIRENativeSelection: Identifiable {
    let id = UUID()
    let client: ENSPIRECatalog
    let song: ENSPIRECatalog.Song
}

struct ENSPIREPlayerView: View {
    @EnvironmentObject private var midi: MIDIManager
    let selection: ENSPIRENativeSelection
    let onClose: () -> Void
    let onBrowse: () -> Void

    @State private var status: ENSPIRECatalog.Playback?
    @State private var error = ""
    @State private var statusError = ""
    @State private var busy = false
    @State private var volumeDraft = 0.0
    @State private var draggingVolume = false
    @State private var baseline = ENSPIREInputEvidence()
    @State private var playbackObservedAt: Date?
    @State private var confirmLeave = false
    private var state: String { status?.state ?? "" }
    private var canTransport: Bool {
        !busy && !midi.isPlaying && !midi.isGuiding && !midi.isRecordingInput
    }
    private var inactive: Bool { ["pause", "stop", "nosong"].contains(state) }
    private var fresh: Bool { status != nil && statusError.isEmpty }
    private var selectedIsLoaded: Bool {
        guard let status else { return false }
        return matchesSelection(status)
    }
    private func matchesSelection(_ playback: ENSPIRECatalog.Playback) -> Bool {
        playback.title.compare(selection.song.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
    private var canResume: Bool {
        fresh && state == "pause" && selectedIsLoaded && (status?.positionSeconds ?? 0) > 0
    }
    private var canVolume: Bool {
        canTransport && fresh && state != "load" && state != "radio" && status?.mainVolume != nil
    }
    private var displayedTitle: String {
        if state == "play", let title = status?.title, !title.isEmpty { return title }
        return selection.song.title
    }
    private var unambiguous: Bool {
        midi.sourceIDs.count == 1 || (midi.selectedSource.map { midi.sourceIDs.contains($0) } ?? false)
    }
    private var pitches: Set<Int> { unambiguous ? midi.activeNotes : [] }
    private var evidence: ENSPIREInputEvidence {
        midi.enspireInputEvidence().since(baseline) ?? .init()
    }
    private var clock: String {
        guard let status, let position = status.positionSeconds, let length = status.lengthSeconds, length > 0 else { return "— / —" }
        return time(position) + " / " + time(length) + "   −" + time(max(0, length - position))
    }
    private func time(_ seconds: Double) -> String {
        let n = Int(min(max(seconds, 0), 999999))
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 8) {
                Text(displayedTitle).font(.title2.weight(.semibold))
                    .lineLimit(2).minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                Text(selectedIsLoaded && !(status?.artist.isEmpty ?? true)
                     ? "Yamaha Disklavier · " + (status?.artist ?? "")
                     : "Yamaha Disklavier · Live MIDI")
                    .font(.caption).foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { transport; Spacer(minLength: 4); navigation }
                    VStack(spacing: 6) { transport; navigation }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(clock).monospacedDigit()
                        Spacer(minLength: 4)
                        Text(busy ? "Waiting for piano…" : (!fresh ? "Status unavailable" : "Piano: " + state))
                    }.font(.caption)
                    if let status, let pos = status.positionSeconds, let duration = status.lengthSeconds, duration > 0 {
                        ProgressView(value: min(1, max(0, pos / duration)))
                    }
                    if let status, !status.title.isEmpty, !selectedIsLoaded {
                        Text(state == "play" ? "Selected: " + selection.song.title : "Piano has loaded: " + status.title)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !statusError.isEmpty { Text(statusError).font(.caption).foregroundStyle(.secondary) }
                    if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.secondary) }
                }
                volumeControls
                inputControls
                LivePitchStaff(notes: pitches, liveMode: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped().allowsHitTesting(false)
                KeyboardView(activeNotes: pitches, followNotes: pitches)
                    .frame(height: max(66, min(160, geo.size.height * 0.23)))
                    .allowsHitTesting(false)
            }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: selection.id) {
            baseline = midi.enspireInputEvidence()
            await poll()
        }
        .onChange(of: midi.selectedSource) { _, _ in resetEvidence() }
        .onChange(of: midi.sourceIDs) { _, _ in resetEvidence() }
        .alert("Leave the Yamaha player?", isPresented: $confirmLeave) {
            Button("Stay", role: .cancel) {}
            Button("Leave without stopping", role: .destructive) { onClose() }
        } message: { Text("The piano did not confirm it stopped. Stop the song on Yamaha's controller before playing imported music.") }
    }

    private var transport: some View {
        HStack(spacing: 6) {
            Button {
                resetEvidence()
                if canResume {
                    command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await selection.client.resume() }
                } else {
                    command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await selection.client.play(selection.song) }
                }
            } label: { Label(canResume ? "Resume" : "Play", systemImage: "play.fill") }
                .accessibilityHint("Resume the paused song or start the selected Yamaha song.")
                .disabled(!canTransport || !fresh || !inactive)
            Button { command(expect: { $0.state == "pause" }) { try await selection.client.pause() } } label: { Label("Pause", systemImage: "pause.fill") }
                .disabled(!canTransport || !fresh || state != "play")
            Button { command(expect: Self.stopped) { try await selection.client.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                .disabled(!canTransport || state == "load" || state == "radio")
            Button {
                resetEvidence()
                command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await selection.client.play(selection.song) }
            } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel("Restart selected song from beginning")
                .disabled(!canTransport || !fresh || !inactive)
        }.buttonStyle(.bordered).font(.caption).fixedSize(horizontal: true, vertical: false)
    }

    private var volumeControls: some View {
        HStack(spacing: 6) {
            Label("Piano volume", systemImage: "speaker.wave.2")
            Slider(value: $volumeDraft, in: 0...100, step: 1, onEditingChanged: { editing in
                draggingVolume = editing
                if !editing { setVolume(Int(volumeDraft.rounded())) }
            })
                .accessibilityLabel("Yamaha piano volume")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: setVolume(min(100, Int(volumeDraft) + 5))
                    case .decrement: setVolume(max(0, Int(volumeDraft) - 5))
                    @unknown default: break
                    }
                }
                .disabled(!canVolume)
            Text(status?.mainVolume == nil ? "—" : "\(Int(volumeDraft))%").monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        }.font(.caption)
    }

    private func setVolume(_ value: Int) {
        guard canVolume, status?.mainVolume != value else { return }
        volumeDraft = Double(value)
        command(expect: { $0.mainVolume == value }, settle: 800_000_000) {
            try await selection.client.setMainVolume(value)
        }
    }

    private static func stopped(_ playback: ENSPIRECatalog.Playback) -> Bool {
        ["stop", "nosong"].contains(playback.state) ||
        (playback.state == "pause" && (playback.positionSeconds ?? .infinity) <= 1)
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            Button("Browse Yamaha") { leave(browse: true) }
                .disabled(!canTransport || !fresh || !inactive)
            Button("My MIDI library") { leave(browse: false) }
                .disabled(!canTransport || state == "load")
        }.buttonStyle(.bordered).font(.caption).fixedSize(horizontal: true, vertical: false)
    }

    private var inputControls: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Picker("MIDI input", selection: Binding(get: { midi.selectedSource }, set: { midi.selectSource($0) })) {
                    Text("All connected sources").tag(Optional<MIDIEndpointRef>.none)
                    ForEach(Array(midi.sourceIDs.enumerated()), id: \.element) { index, endpoint in
                        Text(midi.sources.indices.contains(index) ? midi.sources[index] : "MIDI source").tag(Optional(endpoint))
                    }
                }.pickerStyle(.menu).font(.caption)
                Spacer(minLength: 0)
                Text("\(evidence.attacks) note on · \(evidence.sustain) CC64").font(.caption.monospacedDigit())
            }
            if midi.sourceIDs.isEmpty {
                Text("Connect the piano's MIDI output to this iPad to see live notes.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !unambiguous {
                Text("Select the Disklavier MIDI input above.").font(.caption).foregroundStyle(.secondary)
            } else if state == "play" && evidence.attacks == 0,
                      let since = playbackObservedAt, Date().timeIntervalSince(since) >= 10 {
                Text("Piano is playing, but no MIDI notes have arrived. Check Keyboard Out or try the 5-pin MIDI output.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("The staff shows received notes in real time; a complete scrolling score requires an accessible MIDI file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func resetEvidence() {
        baseline = midi.enspireInputEvidence()
        playbackObservedAt = state == "play" ? Date() : nil
    }
    @MainActor private func apply(_ value: ENSPIRECatalog.Playback) {
        if value.state == "play" && (status?.state != "play" || status?.title != value.title) {
            // Preserve a baseline set before our play command, including attacks during loading.
            if playbackObservedAt == nil { playbackObservedAt = Date() }
        } else if value.state != "play" {
            playbackObservedAt = nil
        }
        status = value
        if let volume = value.mainVolume, !draggingVolume { volumeDraft = Double(volume) }
    }
    @MainActor private func poll() async {
        while !Task.isCancelled {
            if !busy {
                do {
                    let update = try await selection.client.playback()
                    guard !Task.isCancelled else { return }
                    if !busy { apply(update); statusError = "" }
                } catch {
                    if !Task.isCancelled && !busy { statusError = "Piano status unavailable. Check your local network." }
                }
            }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
        }
    }
    private func command(expect: @escaping (ENSPIRECatalog.Playback) -> Bool,
                         settle: UInt64 = 2_500_000_000,
                         _ action: @escaping () async throws -> Void) {
        guard canTransport else { return }
        busy = true; error = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await action()
                try await Task.sleep(nanoseconds: settle)
                for attempt in 0..<3 {
                    do {
                        let update = try await selection.client.playback()
                        apply(update)
                        statusError = ""
                        if expect(update) { return }
                    } catch { statusError = "Could not read the piano's response." }
                    if attempt < 2 { try await Task.sleep(nanoseconds: 750_000_000) }
                }
                error = "The piano did not confirm the requested change."
            } catch {
                self.error = error.localizedDescription
                if let volume = status?.mainVolume { volumeDraft = Double(volume) }
            }
        }
    }
    private func leave(browse: Bool) {
        guard canTransport else { return }
        if fresh && inactive {
            if browse { onBrowse() } else { onClose() }
            return
        }
        guard !browse else { return }
        if state == "radio" { confirmLeave = true; return }
        busy = true; error = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await selection.client.stop()
                try await Task.sleep(nanoseconds: 2_500_000_000)
                let update = try await selection.client.playback()
                apply(update)
                statusError = ""
                if Self.stopped(update) { onClose() } else { confirmLeave = true }
            } catch {
                self.error = error.localizedDescription
                statusError = "Could not confirm playback stopped."
                confirmLeave = true
            }
        }
    }
}
