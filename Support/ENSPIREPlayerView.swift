import SwiftUI
import CoreMIDI
import UniformTypeIdentifiers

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
    @AppStorage("enspireLocalAddress") private var savedAddress = ""
    @AppStorage("enspireDeviceID") private var savedDeviceID = ""
    @State private var replacementClient: ENSPIRECatalog?
    @State private var reconnecting = false
    @State private var statusTime = Date()
    @State private var showScoreImport = false
    @State private var showLinkExplanation = false
    @State private var linkedScore: LinkedScore?
    @State private var linkError = ""
    @State private var historyID = UUID()
    @State private var routingSummary = ""
    @State private var checkingRouting = false
    @State private var autoSelectedSource: MIDIEndpointRef?
    private var client: ENSPIRECatalog { replacementClient ?? selection.client }

    // A user-selected identical performance is a read-only score reference.
    // It never drives MIDI output or modifies the piano's own song.
    private struct LinkedScore {
        let fileName: String
        let song: ImportedMIDI
        let groups: [[Int]]
        let durations: [[Double]]
        let beats: [Double]
        let hands: [[Int]]
        let measures: [Double]
        let guides: [Double]
        let meter: String
        let duration: Double

        init(url: URL) throws {
            let parsed = try ImportedMIDI.read(url)
            let notes = parsed.notes.filter { (21...108).contains(Int($0.span.pitch)) }
            guard !notes.isEmpty, notes.count <= 100_000 else { throw ENSPIRECatalog.Failure.invalidResponse }
            let grouped = Dictionary(grouping: notes, by: { $0.span.start })
            let times = grouped.keys.sorted()
            let columns = times.map { time in
                Dictionary(grouping: grouped[time] ?? [], by: { Int($0.span.pitch) })
            }
            fileName = url.lastPathComponent
            song = parsed
            groups = columns.map { $0.keys.sorted() }
            durations = columns.map { row in
                row.keys.sorted().map { pitch in row[pitch]?.map(\.duration).max() ?? 1 }
            }
            beats = times.map { grouped[$0]?.first?.beat ?? 0 }
            hands = columns.map { $0.keys.sorted().map { $0 < 60 ? 0 : 1 } }
            measures = ScoreTiming.measureStarts(meters: parsed.meters, through: parsed.lastBeat)
            guides = ScoreTiming.halfMeasureGuides(measures: measures, meters: parsed.meters, through: parsed.lastBeat)
            meter = parsed.meters.first.map { "\($0.numerator)/\($0.denominator)" } ?? "4/4"
            duration = parsed.seconds(at: parsed.lastBeat)
        }
        func matchesLength(_ seconds: Double?) -> Bool {
            guard let seconds, seconds > 0, duration > 0 else { return false }
            return abs(seconds - duration) <= max(2, seconds * 0.02)
        }
        func active(at seconds: Double) -> Set<Int> {
            Set(song.notes.lazy.filter { $0.span.start <= seconds && seconds < $0.span.end }
                .map { Int($0.span.pitch) }.filter { (21...108).contains($0) })
        }
    }
    private var scoreAvailable: Bool {
        fresh && selectedIsLoaded && (linkedScore?.matchesLength(status?.lengthSeconds) ?? false)
    }
    private func estimatedPosition(_ now: Date) -> Double {
        guard let status, let position = status.positionSeconds else { return 0 }
        // The native API has around one-second position granularity; do not
        // run far ahead of the last confirmed sample during an interruption.
        let advance = state == "play" && fresh ? min(1.5, max(0, now.timeIntervalSince(statusTime))) : 0
        return min(status.lengthSeconds ?? position, position + advance)
    }
    private var state: String { status?.state ?? "" }
    private var canTransport: Bool {
        !busy && !reconnecting && !midi.isPlaying && !midi.isGuiding && !midi.isRecordingInput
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
                if let score = linkedScore, scoreAvailable {
                    TimelineView(.animation(minimumInterval: 0.05, paused: state != "play")) { timeline in
                        let seconds = estimatedPosition(timeline.date)
                        let beat = score.song.beat(at: seconds)
                        let current: Set<Int> = state == "play" ? score.active(at: seconds) : []
                        VStack(spacing: 4) {
                            SongCursorStaff(groups: score.groups, durations: score.durations,
                                position: max(0, score.beats.lastIndex(where: { $0 <= beat }) ?? 0),
                                beats: score.beats, hands: score.hands, measures: score.measures,
                                guides: score.guides, playhead: beat, activeNotes: current, meter: score.meter,
                                onScrubStart: {}, onScrub: { _ in }, onScrubEnd: {})
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped().allowsHitTesting(false)
                            ScoreZoomBar()
                            KeyboardView(activeNotes: current, followNotes: current)
                                .frame(height: max(66, min(160, geo.size.height * 0.23)))
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    LivePitchStaff(notes: pitches, liveMode: false)
                        .id(historyID)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped().allowsHitTesting(false)
                    KeyboardView(activeNotes: pitches, followNotes: pitches)
                        .frame(height: max(66, min(160, geo.size.height * 0.23)))
                        .allowsHitTesting(false)
                }
                KeyboardRangeBar()
            }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: selection.id) {
            preferDisklavierInput()
            baseline = midi.enspireInputEvidence()
            await poll()
        }
        .onChange(of: midi.selectedSource) { _, _ in resetEvidence() }
        .onChange(of: midi.sourceIDs) { _, _ in preferDisklavierInput(); resetEvidence() }
        .onDisappear {
            if let automatic = autoSelectedSource, midi.selectedSource == automatic { midi.selectSource(nil) }
        }
        .fileImporter(isPresented: $showScoreImport, allowedContentTypes: [.midi]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= 8_000_000 else { throw ENSPIRECatalog.Failure.invalidResponse }
                let score = try LinkedScore(url: url)
                guard selectedIsLoaded, score.matchesLength(status?.lengthSeconds) else {
                    linkError = "This file's duration does not match the loaded Yamaha performance."
                    return
                }
                linkedScore = score; linkError = ""
            } catch { linkError = "Unable to link MIDI: " + error.localizedDescription }
        }
        .alert("Link identical MIDI performance", isPresented: $showLinkExplanation) {
            Button("Choose MIDI file") { showScoreImport = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose the exact same MIDI performance, not another recording with the same title. The score will follow the piano’s reported position approximately; it does not play or replace the Yamaha song.")
        }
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
                    command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await client.resume() }
                } else {
                    command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await client.play(selection.song) }
                }
            } label: { Label(canResume ? "Resume" : "Play", systemImage: "play.fill") }
                .accessibilityHint("Resume the paused song or start the selected Yamaha song.")
                .disabled(!canTransport || !fresh || !inactive)
            Button { command(expect: { $0.state == "pause" }) { try await client.pause() } } label: { Label("Pause", systemImage: "pause.fill") }
                .disabled(!canTransport || !fresh || state != "play")
            Button { command(expect: Self.stopped) { try await client.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                .disabled(!canTransport || !fresh || state == "load" || state == "radio")
            Button {
                resetEvidence()
                command(expect: { $0.state == "play" && self.matchesSelection($0) }) { try await client.play(selection.song) }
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
            try await client.setMainVolume(value)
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
                Text("Piano is playing, but no MIDI notes have arrived. Yamaha must send the piano part to MIDI OUT.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(checkingRouting ? "Checking routing…" : "Check Yamaha MIDI output") {
                    checkingRouting = true
                    Task { @MainActor in
                        defer { checkingRouting = false }
                        do { routingSummary = try await client.midiRouting() }
                        catch { routingSummary = "Routing not available from this firmware. In Yamaha Settings → Connection → MIDI I/O, choose Keyboard Out and USB or MIDI+USB." }
                    }
                }.font(.caption).disabled(checkingRouting || reconnecting)
                if !routingSummary.isEmpty {
                    Text(routingSummary).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Live staff shows actual incoming MIDI notes. It does not predict the next notes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let score = linkedScore {
                    Label(scoreAvailable ? "Linked score · approximate sync" : "Linked score waiting for matching song", systemImage: "music.note")
                        .accessibilityHint(score.fileName)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Unlink") { linkedScore = nil; linkError = "" }.font(.caption)
                } else {
                    Button("Link identical MIDI performance") { showLinkExplanation = true }
                        .font(.caption).disabled(!fresh || !selectedIsLoaded || (status?.lengthSeconds ?? 0) <= 0)
                }
            }
            if !linkError.isEmpty { Text(linkError).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func preferDisklavierInput() {
        guard midi.selectedSource == nil, midi.sourceIDs.count > 1 else { return }
        let matching = midi.sourceIDs.enumerated().compactMap { index, endpoint -> MIDIEndpointRef? in
            guard midi.sources.indices.contains(index) else { return nil }
            let name = midi.sources[index].lowercased()
            return name.contains("disklavier") || name.contains("enspire") ? endpoint : nil
        }
        guard matching.count == 1, let endpoint = matching.first else { return }
        autoSelectedSource = endpoint
        midi.selectSource(endpoint)
    }
    private func resetEvidence() {
        baseline = midi.enspireInputEvidence()
        historyID = UUID()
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
        statusTime = Date()
        if let volume = value.mainVolume, !draggingVolume { volumeDraft = Double(volume) }
    }
    @MainActor private func poll() async {
        var failedReads = 0
        while !Task.isCancelled {
            if !busy && !reconnecting {
                do {
                    let update = try await client.playback()
                    guard !Task.isCancelled else { return }
                    if !busy { apply(update); statusError = ""; failedReads = 0 }
                } catch {
                    guard !Task.isCancelled else { return }
                    if !busy {
                        failedReads += 1
                        statusError = "Piano status unavailable. Checking local network."
                        // Never send transport commands while resolving an address.
                        // Reconnect only to the same stored hardware identity.
                        if failedReads >= 2 && !savedDeviceID.isEmpty {
                            reconnecting = true
                            statusError = "Finding your Disklavier on Wi-Fi…"
                            do {
                                let found = try await ENSPIRECatalog.discover(preferred: client.address, expectedID: savedDeviceID)
                                guard !Task.isCancelled else { return }
                                let recovered = try ENSPIRECatalog(address: found.address)
                                replacementClient = recovered
                                savedAddress = found.address
                                let update = try await recovered.playback()
                                guard !Task.isCancelled else { return }
                                apply(update); statusError = ""
                            } catch {
                                statusError = "Piano not found. Check Wi-Fi or reopen Yamaha library."
                            }
                            reconnecting = false
                            failedReads = 0
                        }
                    }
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
                        let update = try await client.playback()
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
        if !fresh || state == "radio" { confirmLeave = true; return }
        busy = true; error = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await client.stop()
                try await Task.sleep(nanoseconds: 2_500_000_000)
                let update = try await client.playback()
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
