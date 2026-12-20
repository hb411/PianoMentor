import SwiftUI
import CoreMIDI

/// Optional direct control of a user's own piano on the same local network.
/// This view never writes a MIDI file, changes Yamaha settings, or echoes notes.
struct ENSPIRELibraryView: View {
    @EnvironmentObject private var midi: MIDIManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("enspireLocalAddress") private var address = ""
    @State private var client: ENSPIRECatalog?
    @State private var device: ENSPIRECatalog.Device?
    @State private var songs: [ENSPIRECatalog.Song] = []
    @State private var selectedID: Int?
    @State private var search = ""
    @State private var status: ENSPIRECatalog.Playback?
    @State private var busy = false
    @State private var message = ""
    @State private var failure = false
    private var selected: ENSPIRECatalog.Song? { songs.first { $0.id == selectedID } }
    private var filtered: [ENSPIRECatalog.Song] {
        search.isEmpty ? songs : songs.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
    private var canTransport: Bool { client != nil && !busy && !midi.isPlaying }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section("Local ENSPIRE connection") {
                        TextField("Piano IP address", text: $address)
                            .keyboardType(.decimalPad).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(busy)
                            .onChange(of: address) { _, _ in
                                client = nil; device = nil; songs = []; selectedID = nil; status = nil
                                message = ""; failure = false
                            }
                        Button {
                            connect()
                        } label: {
                            if busy { ProgressView() } else { Label("Connect and load built-in songs", systemImage: "wifi") }
                        }.disabled(busy || midi.isPlaying)
                        if let device {
                            LabeledContent("Connected model", value: device.model.isEmpty ? "ENSPIRE" : device.model)
                            if !device.firmware.isEmpty { LabeledContent("Firmware", value: device.firmware) }
                            Text("\(songs.count) built-in songs returned").font(.caption.monospacedDigit())
                        }
                        if !message.isEmpty {
                            Text(message).font(.caption).foregroundStyle(failure ? Color.red : Color.secondary)
                        }
                        Text("Use the piano’s IP address from ENSPIRE network settings and the same Wi-Fi. Only local catalogue metadata and explicit playback commands are requested. No Yamaha settings are changed.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if client != nil {
                        Section("Play on Disklavier") {
                            if let selected { Text(selected.title).font(.headline) }
                            else { Text("Select a title below").foregroundStyle(.secondary) }
                            Button {
                                guard let selected else { return }
                                command { try await $0.play(selected) }
                            } label: { Label("Play selected song", systemImage: "play.fill") }
                                .disabled(!canTransport || selected == nil || status?.state == "play" || status?.state == "radio" || status?.state == "load")
                            HStack {
                                Button { command { try await $0.pause() } } label: { Label("Pause", systemImage: "pause.fill") }
                                    .buttonStyle(.bordered)
                                Button { command { try await $0.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                                    .buttonStyle(.bordered)
                                Button { refreshStatus() } label: { Label("Status", systemImage: "arrow.clockwise") }
                                    .buttonStyle(.bordered)
                            }.disabled(!canTransport)
                            if let status {
                                if !status.title.isEmpty { Text("Piano reports: " + status.title) }
                                if !status.artist.isEmpty { Text(status.artist).font(.caption) }
                                Text("Transport: " + status.state).font(.caption)
                                if let seconds = status.positionSeconds, let length = status.lengthSeconds {
                                    Text("\(elapsed(seconds)) / \(elapsed(length))").font(.caption.monospacedDigit())
                                }
                            }
                            Text("Status is a snapshot, not a note stream. Stop a playing song before selecting another. Playback continues on the piano if you close this screen.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Section("Built-in songs") {
                            TextField("Search song titles", text: $search)
                            ForEach(filtered) { song in
                                Button {
                                    selectedID = song.id
                                } label: {
                                    HStack {
                                        Text(song.title).foregroundStyle(.primary)
                                        Spacer()
                                        if selectedID == song.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(selectedID == song.id ? .isSelected : [])
                            }
                            if filtered.isEmpty { Text("No matching titles").foregroundStyle(.secondary) }
                        }
                    }
                    Section("MIDI reception") {
                        Picker("MIDI input", selection: Binding(get: { midi.selectedSource }, set: { midi.selectSource($0) })) {
                            Text("All connected sources").tag(Optional<MIDIEndpointRef>.none)
                            ForEach(Array(midi.sourceIDs.enumerated()), id: \.element) { index, endpoint in
                                Text(index < midi.sources.count ? midi.sources[index] : "MIDI source").tag(Optional(endpoint))
                            }
                        }.disabled(midi.isRecordingInput)
                        Text(midi.inputDiagnostics).font(.caption.monospacedDigit())
                        if !midi.sourceActivity.isEmpty { Text(midi.sourceActivity).font(.caption.monospacedDigit()) }
                        Button("Reset input counters") { midi.resetInputDiagnostics() }
                        Button("Refresh MIDI sources") { midi.refresh() }
                        Text("Play a physical key, then reset the counters and play a built-in song. The keyboard and staff below show only notes actually received via MIDI. The full score requires a permitted MIDI file; catalogue access alone cannot supply it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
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
            .navigationTitle("Disklavier Built-in Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy) }
        }.interactiveDismissDisabled(busy)
    }

    private func elapsed(_ seconds: Double) -> String {
        let n = Int(min(seconds, 999999))
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    private func connect() {
        guard !busy, !midi.isPlaying else { return }
        busy = true; message = ""; failure = false
        client = nil; device = nil; songs = []; selectedID = nil; status = nil
        let input = address
        Task { @MainActor in
            defer { busy = false }
            do {
                let candidate = try ENSPIRECatalog(address: input)
                let identity = try await candidate.identify()
                let catalogue = try await candidate.songs()
                client = candidate; device = identity; songs = catalogue
                message = "Loaded catalogue. Song files have not been downloaded."
                status = try? await candidate.playback()
            } catch {
                failure = true
                message = error.localizedDescription + " Check the IP address and iPad Settings → Privacy & Security → Local Network."
            }
        }
    }

    private func refreshStatus() {
        guard let client, canTransport else { return }
        busy = true; failure = false; message = ""
        Task { @MainActor in
            defer { busy = false }
            do { status = try await client.playback() }
            catch { status = nil; failure = true; message = error.localizedDescription }
        }
    }

    private func command(_ action: @escaping (ENSPIRECatalog) async throws -> Void) {
        guard let client, canTransport else { return }
        busy = true; failure = false; message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await action(client)
                // ENSPIRE can take a moment to load a song. Do not retry or
                // dispatch an additional transport action while it loads.
                try await Task.sleep(nanoseconds: 2_500_000_000)
                status = try? await client.playback()
                message = "Piano accepted the request. Check actual playback and MIDI reception."
            } catch { failure = true; message = error.localizedDescription }
        }
    }
}
