import SwiftUI
import CoreMIDI

/// Optional controller and passive MIDI monitor for the user's own piano.
/// Shows only actual incoming notes; never substitutes a matching title or
/// retransmits notes, and never modifies any Yamaha MIDI I/O setting.
struct ENSPIRELibraryView: View {
    private let onSelectSong: ((ENSPIRECatalog, ENSPIRECatalog.Song) -> Void)?
    init(onSelectSong: ((ENSPIRECatalog, ENSPIRECatalog.Song) -> Void)? = nil) {
        self.onSelectSong = onSelectSong
    }
    @EnvironmentObject private var midi: MIDIManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("enspireLocalAddress") private var savedAddress = ""
    @AppStorage("enspireDeviceID") private var savedDeviceID = ""
    @State private var address = ""
    @State private var client: ENSPIRECatalog?
    @State private var attemptedSavedConnection = false
    @State private var device: ENSPIRECatalog.Device?
    @State private var songs: [ENSPIRECatalog.Song] = []
    @State private var selectedID: Int?
    @State private var browse = false
    @State private var pendingNativeSong: ENSPIRECatalog.Song?
    @State private var search = ""
    @State private var status: ENSPIRECatalog.Playback?
    @State private var busy = false
    @State private var connectionAlert = false
    @State private var connectionStage = ""
    @State private var message = ""
    @State private var statusError = ""
    @State private var route = "USB"
    @State private var outputPort = "Unknown"
    @State private var local = "Unknown"
    @State private var outputMode = "Unknown"
    @State private var nativeKind = "Built-in solo piano"
    @State private var sample: Sample?
    @State private var physical: Result?
    @State private var native: Result?

    private struct Sample {
        let native: Bool
        let baseline: ENSPIREInputEvidence
        let started: Date
        let source: MIDIEndpointRef?
        let endpoints: [MIDIEndpointRef]
        let generation: Int
        let routing: String
        let status: ENSPIRECatalog.Playback?
    }
    private struct Result {
        let evidence: ENSPIREInputEvidence
        let seconds: Int
        let routing: String
        let transport: String
        var line: String { "\(seconds)s · \(routing)\n\(evidence.summary)\n\(transport)" }
    }
    private var selected: ENSPIRECatalog.Song? { songs.first { $0.id == selectedID } }
    private var idle: Bool { !midi.isPlaying && !midi.isGuiding && !midi.isRecordingInput }
    private var hasUnambiguousSource: Bool { midi.sourceIDs.count == 1 || midi.selectedSource != nil }
    private var canTransport: Bool { client != nil && idle && !busy && sample == nil }
    private var routing: String {
        let label = midi.selectedSource.flatMap { endpoint in
            midi.sourceIDs.firstIndex(of: endpoint).flatMap { midi.sources.indices.contains($0) ? midi.sources[$0] : nil }
        } ?? (midi.sources.count == 1 ? midi.sources[0] : "All MIDI sources")
        let localLabel = outputMode == "Ensemble Out" ? "n/a" : local
        return "\(route) · Port \(outputPort) · \(outputMode) · Local \(localLabel) · \(label)"
    }
    private var report: String {
        var lines = ["PianoMentor ENSPIRE MIDI diagnostic"]
        if let device { lines.append("Model \(device.model), firmware \(device.firmware)") }
        if let physical { lines.append("Physical keys: " + physical.line) }
        if let native { lines.append("Native playback: " + native.line) }
        return lines.joined(separator: "\n\n")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    connectionSection
                    if client != nil {
                        if onSelectSong == nil { transportSection }
                        else {
                            Section("Yamaha music library") {
                                Button { search = ""; browse = true } label: {
                                    Label("Browse built-in songs (\(songs.count))", systemImage: "music.note.list")
                                }.disabled(songs.isEmpty || busy)
                            }
                        }
                    }
                    if onSelectSong == nil {
                        inputSection
                        comparisonSection
                    }
                }
                if onSelectSong == nil {
                VStack(spacing: 4) {
                    HStack {
                        Text("Live MIDI pitches").font(.caption.bold())
                        Spacer()
                        Text("\(midi.activeNotes.count) held").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    LivePitchStaff(notes: midi.activeNotes, liveMode: true)
                        .frame(height: 100).clipped().allowsHitTesting(false)
                    KeyboardView(activeNotes: midi.activeNotes, followNotes: midi.activeNotes)
                        .frame(height: 82).allowsHitTesting(false)
                }.padding(8)
                }
            }
            .navigationTitle(onSelectSong == nil ? "Disklavier live monitor" : "Yamaha music library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy || sample != nil) }
            .sheet(isPresented: $browse, onDismiss: {
                if let song = pendingNativeSong, let client, let onSelectSong {
                    pendingNativeSong = nil
                    onSelectSong(client, song)
                }
            }) {
                NavigationStack {
                    ENSPIRESongBrowserList(songs: songs, selectedID: selectedID, search: $search) { song in
                        selectedID = song.id
                        if onSelectSong != nil { pendingNativeSong = song }
                        browse = false
                    }
                    .navigationTitle("Disklavier songs")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { browse = false } }
                }
            }
            .task(id: client?.address) { await pollStatus() }
            .task {
                if !attemptedSavedConnection {
                    attemptedSavedConnection = true
                    address = savedAddress
                    if onSelectSong != nil || !savedAddress.isEmpty { connect(automatic: true) }
                }
            }
        }
        .interactiveDismissDisabled(busy || sample != nil)
        .alert("Disklavier connection", isPresented: $connectionAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(message) }
    }

    private var connectionSection: some View {
        Section("Local ENSPIRE connection") {
            Button { connect(automatic: true) } label: {
                Label(busy ? (connectionStage.isEmpty ? "Working…" : connectionStage) : "Find piano automatically", systemImage: "wifi")
            }.disabled(busy || sample != nil || !idle)
            TextField("Piano IP address (manual alternative)", text: Binding(get: { address }, set: { value in
                address = value
                client = nil; device = nil; songs = []; selectedID = nil; status = nil
                message = ""; statusError = ""
            }))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(busy || sample != nil)
            Button("Connect using this address") { connect() }
                .disabled(busy || sample != nil || !idle || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let device {
                LabeledContent("Model / firmware", value: "\(device.model) / \(device.firmware)")
            }
            if !message.isEmpty { Text(message).font(.caption) }
            Text("Connect on the same local network. MIDI monitoring also works without Wi-Fi.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var transportSection: some View {
        Section("Native playback") {
            Button { search = ""; browse = true } label: {
                Label("Browse built-in songs (\(songs.count))", systemImage: "music.note.list")
            }.disabled(songs.isEmpty || busy || sample != nil)
            if let selected { Text(selected.title).font(.headline) }
            HStack {
                Button {
                    if let selected { command { try await $0.play(selected) } }
                } label: { Label("Play", systemImage: "play.fill") }
                .buttonStyle(.bordered)
                .disabled(!canTransport || selected == nil || status == nil || ["play", "radio", "load"].contains(status?.state ?? ""))
                Button { command { try await $0.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.bordered).disabled(!canTransport || status?.state == "load")
            }
            if let status {
                if !status.title.isEmpty { Text(status.title).font(.headline) }
                if !status.artist.isEmpty { Text(status.artist).font(.caption) }
                Text("Piano reports: " + status.state).font(.caption)
                if let position = status.positionSeconds, let length = status.lengthSeconds {
                    Text("\(elapsed(position)) / \(elapsed(length))").font(.caption.monospacedDigit())
                }
            }
            if !statusError.isEmpty { Text(statusError).font(.caption).foregroundStyle(.secondary) }
            Text("You can also start a song using Yamaha's controller. This screen reads playback status and incoming MIDI, not a stored score. Leaving does not stop the piano.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var inputSection: some View {
        Section("MIDI input") {
            Picker("Input source", selection: Binding(get: { midi.selectedSource }, set: { midi.selectSource($0) })) {
                Text("All connected sources").tag(Optional<MIDIEndpointRef>.none)
                ForEach(Array(midi.sourceIDs.enumerated()), id: \.element) { index, endpoint in
                    Text(index < midi.sources.count ? midi.sources[index] : "MIDI source").tag(Optional(endpoint))
                }
            }.disabled(sample != nil || midi.isRecordingInput)
            if midi.sourceIDs.isEmpty { Text("No MIDI input endpoint detected.").foregroundStyle(.secondary) }
            else if !hasUnambiguousSource { Text("Select the Disklavier or its MIDI adapter before testing.").font(.caption) }
            Text(midi.enspireInputEvidence().summary).font(.caption.monospacedDigit())
            if !midi.sourceActivity.isEmpty { Text(midi.sourceActivity).font(.caption) }
            Button("Refresh MIDI sources") { midi.refresh() }.disabled(sample != nil)
            DisclosureGroup("Record the Yamaha settings used for this test") {
                Picker("MIDI connection", selection: $route) {
                    Text("USB").tag("USB")
                    Text("5-pin MIDI OUT").tag("DIN")
                    Text("5-pin MIDI via Bluetooth").tag("DIN Bluetooth")
                }
                Picker("MIDI OUT Port", selection: $outputPort) {
                    Text("Not checked").tag("Unknown"); Text("MIDI+USB").tag("MIDI+USB"); Text("USB").tag("USB"); Text("MIDI").tag("MIDI")
                }
                Picker("MIDI OUT", selection: $outputMode) {
                    Text("Not checked").tag("Unknown")
                    Text("Keyboard Out").tag("Keyboard Out")
                    Text("Ensemble Out").tag("Ensemble Out")
                }
                if outputMode != "Ensemble Out" {
                    Picker("Local", selection: $local) {
                        Text("Not checked").tag("Unknown"); Text("On").tag("On"); Text("Off").tag("Off")
                    }
                }
                Text("Ensemble OFF in Yamaha playback means piano solo, not MIDI OFF. It is separate from the MIDI OUT setting Ensemble Out.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("These labels do not change the piano. Set the actual values in Yamaha MIDI I/O. Restore Local ON after a Local OFF test.")
                    .font(.caption).foregroundStyle(.secondary)
            }.disabled(sample != nil)
        }
    }

    private var comparisonSection: some View {
        Section("Compare physical keys and native playback") {
            if let sample {
                Text(sample.native ? "Allow the native song to play for at least 10 seconds. Do not touch the keys." : "Play and release three keys by hand, then press Finish.")
                    .font(.subheadline)
                if let difference = midi.enspireInputEvidence().since(sample.baseline) {
                    Text(difference.summary).font(.caption.monospacedDigit())
                }
                Button("Finish test") { finishSample() }
                Button("Cancel test") { self.sample = nil }
            } else {
                Button("1. Start physical-key test") { startSample(native: false) }
                    .disabled(!idle || busy || !hasUnambiguousSource)
                Picker("Native test source", selection: $nativeKind) {
                    Text("Built-in solo piano").tag("Built-in solo piano")
                    Text("My recording").tag("My recording")
                    Text("Downloaded or USB song").tag("Downloaded or USB song")
                    Text("Other ENSPIRE playback").tag("Other ENSPIRE playback")
                }
                Button("2. Start native playback test") { startSample(native: true) }
                    .disabled(!idle || busy || !hasUnambiguousSource)
                Text("Stop playback for test 1. For test 2, start a solo piano song first, then sample. For an ensemble song, incoming notes may be accompaniment rather than acoustic key movement.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let physical {
                Text("Physical keys").font(.headline)
                Text(physical.line).font(.caption.monospacedDigit())
            }
            if let native {
                Text("Native playback").font(.headline)
                Text(native.line).font(.caption.monospacedDigit())
            }
            if let physical, let native {
                if native.seconds < 10 {
                    Text("Native test was shorter than 10 seconds; repeat it during sustained playback.").font(.caption)
                } else if physical.routing != native.routing {
                    Text("The routes differ; repeat both tests using the same settings.").font(.caption)
                } else if physical.evidence.attacks == 0 {
                    Text("No physical-key reference detected. Check the MIDI cable and source before interpreting playback.").font(.caption)
                } else if native.evidence.attacks > 0 {
                    Text("Native test received note messages. With a solo piece and no manual playing, check that the staff and keys follow the piano.").font(.caption)
                } else {
                    Text("Physical keys transmit notes, but native playback sent no note-on events during this sample. Compare another supported output route. FE is a connection heartbeat; CC64 is sustain, not pitch.").font(.caption)
                }
                ShareLink(item: report) { Label("Share test report", systemImage: "square.and.arrow.up") }
            }
        }
    }

    private func startSample(native: Bool) {
        guard sample == nil, hasUnambiguousSource, idle else { return }
        sample = .init(native: native, baseline: midi.enspireInputEvidence(), started: Date(),
                       source: midi.selectedSource, endpoints: midi.sourceIDs, generation: midi.enspireDiagnosticsGeneration,
                       routing: routing, status: status)
    }
    private func finishSample() {
        guard let sample else { return }
        self.sample = nil
        guard sample.source == midi.selectedSource, sample.endpoints == midi.sourceIDs,
              sample.generation == midi.enspireDiagnosticsGeneration, idle,
              let difference = midi.enspireInputEvidence().since(sample.baseline) else {
            message = "MIDI sources or counters changed. Please repeat the sample."
            return
        }
        let seconds = max(0, Int(Date().timeIntervalSince(sample.started)))
        let advanced = sample.status.flatMap { start in
            status.map { end in
                start.state == "play" && end.state == "play" && start.title == end.title &&
                (end.positionSeconds ?? 0) > (start.positionSeconds ?? 0)
            }
        } ?? false
        let transport = sample.native ? nativeKind + " · " + (advanced ? "Playback position advanced over Wi-Fi" : "Playback not network-confirmed; verify by observation") : "Manual-key reference"
        let result = Result(evidence: difference, seconds: seconds, routing: sample.routing, transport: transport)
        if sample.native { native = result } else { physical = result }
    }
    private func elapsed(_ seconds: Double) -> String {
        let n = Int(min(seconds, 999999))
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    private func connect(automatic: Bool = false) {
        guard !busy, idle, sample == nil else { return }
        busy = true; message = ""; statusError = ""; connectionStage = "Identifying piano…"
        client = nil; device = nil; songs = []; selectedID = nil; status = nil
        let input = address
        let expectedID = savedDeviceID.isEmpty ? nil : savedDeviceID
        Task { @MainActor in
            defer { busy = false; connectionStage = "" }
            var stage = "Identify piano"
            do {
                let candidate: ENSPIRECatalog
                let identified: ENSPIRECatalog.Device
                if automatic {
                    if let remembered = try? ENSPIRECatalog(address: input),
                       let reply = try? await remembered.identify(timeout: 1.5),
                       expectedID == nil || reply.id == expectedID {
                        candidate = remembered; identified = reply
                    } else {
                        connectionStage = "Finding Disklavier on Wi-Fi…"
                        let found = try await ENSPIRECatalog.discover(preferred: input, expectedID: expectedID)
                        candidate = try ENSPIRECatalog(address: found.address)
                        identified = found.device
                    }
                } else {
                    candidate = try ENSPIRECatalog(address: input)
                    identified = try await candidate.identify()
                }
                device = identified
                address = candidate.address
                savedAddress = candidate.address
                savedDeviceID = identified.id
                client = candidate
                stage = "Read built-in songs"; connectionStage = "Reading Yamaha library…"
                songs = try await candidate.songs()
                message = "Connected · \(songs.count) built-in songs."
                connectionStage = "Checking playback…"
                status = try? await candidate.playback()
                if onSelectSong != nil && !songs.isEmpty { search = ""; browse = true }
            } catch {
                let detail = error as NSError
                message = stage + " failed: " + error.localizedDescription + " (\(detail.domain) \(detail.code)). Check iPad Settings → Privacy & Security → Local Network or enter the piano's current IP address manually."
                connectionAlert = true
            }
        }
    }
    @MainActor private func pollStatus() async {
        guard let candidate = client else { return }
        while !Task.isCancelled {
            if !busy {
                do {
                    let update = try await candidate.playback()
                    guard !Task.isCancelled, client?.address == candidate.address else { return }
                    if !busy { status = update; statusError = "" }
                } catch {
                    guard !Task.isCancelled, client?.address == candidate.address else { return }
                    if !busy { status = nil; statusError = "Status unavailable. Check local network access." }
                }
            }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
        }
    }
    private func command(_ action: @escaping (ENSPIRECatalog) async throws -> Void) {
        guard let client, canTransport else { return }
        busy = true; message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await action(client)
                try await Task.sleep(nanoseconds: 2_500_000_000)
                status = try? await client.playback()
                message = "Request sent. Check the piano's actual playback and MIDI reception."
            } catch { message = error.localizedDescription }
        }
    }
}


// Shared by the initial Yamaha library and the in-player song browser.
// Keep selection callbacks separate from browse presentation and preserve IDs.
struct ENSPIRESongBrowserList: View {
    let songs: [ENSPIRECatalog.Song]
    let selectedID: Int?
    @Binding var search: String
    var loading = false
    var error = ""
    var onRetry: (() -> Void)? = nil
    var onSelect: (ENSPIRECatalog.Song) -> Void

    init(songs: [ENSPIRECatalog.Song], selectedID: Int?, search: Binding<String>,
         loading: Bool = false, error: String = "", onRetry: (() -> Void)? = nil,
         onSelect: @escaping (ENSPIRECatalog.Song) -> Void) {
        self.songs = songs; self.selectedID = selectedID; self._search = search
        self.loading = loading; self.error = error; self.onRetry = onRetry; self.onSelect = onSelect
    }

    private enum Scope: Hashable {
        case grouped, alphabetical, category(String)
    }
    @State private var scope: Scope = .grouped
    private var categories: [ENSPIRECatalog.SongSection] { ENSPIRECatalog.songSections(songs) }
    private var hasCategories: Bool { songs.contains { $0.category != nil } }
    private var matched: [ENSPIRECatalog.Song] { ENSPIRECatalog.sortedSongs(songs, search: search) }
    private var visible: [ENSPIRECatalog.Song] {
        if case .category(let title) = scope, hasCategories {
            return matched.filter { ($0.category ?? "Uncategorized") == title }
        }
        return matched
    }

    var body: some View {
        List {
            if loading { ProgressView("Reading Yamaha songs…") }
            if !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(.secondary)
                if let onRetry { Button("Try again", action: onRetry) }
            }
            if hasCategories {
                Picker("Collection", selection: $scope) {
                    Text("All categories").tag(Scope.grouped)
                    Text("All titles A–Z").tag(Scope.alphabetical)
                    ForEach(categories) { section in
                        Text("\(section.title) (\(section.songs.count))").tag(Scope.category(section.title))
                    }
                }
            }
            if scope == .grouped && hasCategories {
                ForEach(ENSPIRECatalog.songSections(visible)) { section in
                    Section("\(section.title) (\(section.songs.count))") {
                        ForEach(section.songs) { song in songRow(song, showCategory: false) }
                    }
                }
            } else {
                ForEach(visible) { song in
                    songRow(song, showCategory: scope == .alphabetical && hasCategories)
                }
            }
            if !loading && !songs.isEmpty && visible.isEmpty {
                Text("No matching songs").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $search, prompt: "Search Yamaha songs")
        .onChange(of: songs) { _, _ in
            if case .category(let title) = scope, !categories.contains(where: { $0.title == title }) { scope = .grouped }
        }
    }

    private func songRow(_ song: ENSPIRECatalog.Song, showCategory: Bool) -> some View {
        Button { onSelect(song) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).foregroundStyle(.primary)
                    let subtitle = [song.artist, showCategory ? song.category ?? "" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selectedID == song.id { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
    }
}
