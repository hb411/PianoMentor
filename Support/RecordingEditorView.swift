import SwiftUI

struct RecordingEditSelection: Identifiable {
    let url: URL
    var id: URL { url }
}

struct RecordingEditorView: View {
    let url: URL
    let onSave: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MIDIRecordingEdit?
    @State private var selectedID: UUID?
    @State private var undoStack: [MIDIRecordingEdit] = []
    @State private var error = ""
    @State private var grid: Double = 0.25

    private var selectedNote: MIDIRecordingEdit.Note? {
        draft?.notes.first { $0.id == selectedID }
    }
    private func change(_ update: (inout MIDIRecordingEdit) -> Void) {
        guard var value = draft else { return }
        undoStack.append(value)
        if undoStack.count > 30 { undoStack.removeFirst() }
        update(&value)
        draft = value
        error = ""
    }
    private func editNote(_ update: (inout MIDIRecordingEdit.Note) -> Void) {
        change { d in
            guard let index = d.notes.firstIndex(where: { $0.id == selectedID }) else { return }
            update(&d.notes[index])
        }
    }
    private func addNote() {
        guard let d = draft else { return }
        let n = MIDIRecordingEdit.Note(pitch: selectedNote?.pitch ?? 60, channel: selectedNote?.channel ?? 0,
            velocity: selectedNote?.velocity ?? 75, start: selectedNote.map { $0.start + $0.duration + 0.005 } ?? 0,
            duration: d.secondsPerBeat * grid)
        change { $0.notes.append(n) }
        selectedID = n.id
    }
    private func undo() {
        guard let old = undoStack.popLast() else { return }
        draft = old
        if !old.notes.contains(where: { $0.id == selectedID }) { selectedID = old.notes.first?.id }
        error = ""
    }
    private func save() {
        guard let draft else { return }
        do {
            let data = try draft.encode()
            let folder = url.deletingLastPathComponent()
            let name = String(url.deletingPathExtension().lastPathComponent.prefix(120)) + " - edited " + String(UUID().uuidString.prefix(6))
            let output = folder.appendingPathComponent(name).appendingPathExtension("mid")
            try data.write(to: output, options: [.withoutOverwriting])
            dismiss()
            onSave(output)
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let d = draft {
                    List {
                        Section("Recording") {
                            Text(url.deletingPathExtension().lastPathComponent)
                            Text("\(d.notes.count) notes · \(d.sustainCount) original sustain events preserved")
                                .font(.caption).foregroundStyle(.secondary)
                            Stepper("Beat reference: \(Int(d.bpm.rounded())) BPM", value: Binding(
                                get: { d.bpm },
                                set: { v in change { $0.bpm = v } }
                            ), in: 30...300, step: 1)
                            Text("The beat reference sets the rhythmic grid. It does not speed up the original recording.")
                                .font(.caption).foregroundStyle(.secondary)
                            Picker("Rhythm grid", selection: $grid) {
                                Text("1/16").tag(0.25)
                                Text("1/8").tag(0.5)
                                Text("1/4").tag(1.0)
                                Text("1/2").tag(2.0)
                            }.pickerStyle(.segmented)
                            HStack {
                                Button { addNote() } label: { Label("Add note", systemImage: "plus.circle") }
                                Spacer()
                                Button { undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                                    .disabled(undoStack.isEmpty)
                            }.buttonStyle(.borderless)
                        }
                        if let n = selectedNote {
                            Section("Edit \(n.name) · channel \(n.channel + 1)") {
                                Stepper("Pitch: \(n.name)", value: Binding(get: { n.pitch }, set: { v in editNote { $0.pitch = v } }), in: 0...127)
                                HStack {
                                    Text("Attack")
                                    Slider(value: Binding(get: { Double(n.velocity) }, set: { v in editNote { $0.velocity = Int(v.rounded()) } }), in: 1...127, step: 1)
                                        .accessibilityLabel("MIDI attack velocity")
                                    Text("\(n.velocity)").monospacedDigit()
                                }
                                Stepper(value: Binding(
                                    get: { n.start / d.secondsPerBeat },
                                    set: { v in editNote { $0.start = max(0, v * d.secondsPerBeat) } }
                                ), in: 0...max(100_000, n.start / d.secondsPerBeat + 4), step: grid) {
                                    Text("Start beat: \(n.start / d.secondsPerBeat + 1, specifier: "%.3f")")
                                }
                                Button("Align start to rhythm grid") {
                                    editNote { $0.start = max(0, ($0.start / d.secondsPerBeat / grid).rounded() * grid * d.secondsPerBeat) }
                                }
                                Stepper(value: Binding(
                                    get: { n.duration / d.secondsPerBeat },
                                    set: { v in editNote { $0.duration = max(0.01, v * d.secondsPerBeat) } }
                                ), in: 0...max(100_000, n.duration / d.secondsPerBeat + 4), step: grid) {
                                    Text("Held: \(n.duration / d.secondsPerBeat, specifier: "%.3f") beats")
                                }
                                HStack {
                                    ForEach([0.25, 0.5, 1.0, 2.0, 4.0], id: \.self) { beats in
                                        Button(beats == 0.25 ? "1/16" : beats == 0.5 ? "1/8" : beats == 1 ? "1/4" : beats == 2 ? "1/2" : "1/1") {
                                            editNote { $0.duration = beats * d.secondsPerBeat }
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                                Button(role: .destructive) {
                                    change { $0.notes.removeAll { $0.id == selectedID } }
                                    selectedID = draft?.notes.first?.id
                                } label: { Label("Delete selected note", systemImage: "trash") }
                            }
                        }
                        if !error.isEmpty { Text(error).foregroundStyle(.red) }
                        Section("Select a note") {
                            ForEach(d.notes.sorted { a, b in a.start == b.start ? a.pitch < b.pitch : a.start < b.start }) { n in
                                Button { selectedID = n.id } label: {
                                    HStack {
                                        Image(systemName: selectedID == n.id ? "checkmark.circle.fill" : "music.note")
                                            .foregroundStyle(selectedID == n.id ? Color.accentColor : Color.secondary)
                                        Text(n.name).font(.headline).frame(minWidth: 48, alignment: .leading)
                                        Spacer()
                                        Text("Beat \(n.start / d.secondsPerBeat + 1, specifier: "%.2f")")
                                        Text("Held \(n.duration / d.secondsPerBeat, specifier: "%.2f")")
                                        Text("Attack \(n.velocity)")
                                    }.font(.caption.monospacedDigit())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.listStyle(.insetGrouped)
                } else if !error.isEmpty {
                    ContentUnavailableView("Cannot edit this recording", systemImage: "exclamationmark.triangle", description: Text(error))
                } else {
                    ProgressView("Opening recording…")
                }
            }
            .navigationTitle("Edit recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save edited copy") { save() }.disabled(draft == nil)
                }
            }
            .task {
                do {
                    let parsed = try MIDIRecordingEdit(data: Data(contentsOf: url))
                    draft = parsed
                    selectedID = parsed.notes.first?.id
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
