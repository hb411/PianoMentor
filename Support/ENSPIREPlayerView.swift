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
    @State private var busy = false
    @State private var baseline = ENSPIREInputEvidence()
    @State private var playbackObservedAt: Date?
    @State private var confirmLeave = false
    private var state: String { status?.state ?? "" }
    private var canTransport: Bool {
        !busy && !midi.isPlaying && !midi.isGuiding && !midi.isRecordingInput
    }
    private var inactive: Bool { ["pause", "stop", "nosong"].contains(state) }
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
                Text(selection.song.title).font(.title2.weight(.semibold))
                    .lineLimit(2).minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                Text("Yamaha Disklavier • Live MIDI").font(.caption).foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { transport; Spacer(minLength: 4); navigation }
                    VStack(spacing: 6) { transport; navigation }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(clock).monospacedDigit()
                        Spacer(minLength: 4)
                        Text(state.isEmpty ? "Status unavailable" : "Piano: " + state)
                    }.font(.caption)
                    if let status, let pos = status.positionSeconds, let duration = status.lengthSeconds, duration > 0 {
                        ProgressView(value: min(1, max(0, pos / duration)))
                    }
                    if let status, !status.title.isEmpty, status.title != selection.song.title {
                        Text("Piano reports: " + status.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.secondary) }
                }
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
                command { try await selection.client.play(selection.song) }
            } label: { Label("Play from start", systemImage: "play.fill") }
                .accessibilityHint("Start the selected Yamaha song from the beginning.")
                .disabled(!canTransport || !inactive)
            Button { command { try await selection.client.pause() } } label: { Label("Pause", systemImage: "pause.fill") }
                .disabled(!canTransport || state != "play")
            Button { command { try await selection.client.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                .disabled(!canTransport || state == "load" || state == "radio")
        }.buttonStyle(.bordered).font(.caption).fixedSize(horizontal: true, vertical: false)
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            Button("Browse Yamaha") { leave(browse: true) }
                .disabled(!canTransport || !inactive)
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
    }
    @MainActor private func poll() async {
        while !Task.isCancelled {
            if !busy {
                do {
                    let update = try await selection.client.playback()
                    guard !Task.isCancelled else { return }
                    if !busy { apply(update); error = "" }
                } catch {
                    if !Task.isCancelled && !busy { status = nil; self.error = "Piano status unavailable. Check your local network." }
                }
            }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
        }
    }
    private func command(_ action: @escaping () async throws -> Void) {
        guard canTransport else { return }
        busy = true; error = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await action()
                try await Task.sleep(nanoseconds: 2_500_000_000)
                apply(try await selection.client.playback())
            } catch { status = nil; self.error = error.localizedDescription }
        }
    }
    private func leave(browse: Bool) {
        guard canTransport else { return }
        if inactive {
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
                apply(try await selection.client.playback())
            } catch { status = nil; self.error = error.localizedDescription }
            if inactive { onClose() } else { confirmLeave = true }
        }
    }
}
