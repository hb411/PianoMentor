import SwiftUI

struct RecordingEditSelection: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Single-bar editing uses the same grand-staff geometry and keyboard as the
/// regular player. Attacks remain at recorded times until explicitly edited.
private struct RecordingMeasureStaff: View {
    let notes: [MIDIRecordingEdit.Note]
    let selectedID: UUID?
    let bar: Int
    let secondsPerBeat: Double
    let meter: MIDIRecording.Meter
    let grid: Double
    let adding: Bool
    let previewBeat: Double?
    let onSelect: (UUID) -> Void
    let onAdd: (Int, Double) -> Void
    @AppStorage("showScoreHandColors") private var showHandColors = false

    private func degree(_ pitch: Int) -> Int {
        (pitch / 12 - 1) * 7 + [0,0,1,2,2,3,3,4,5,5,6,6][pitch % 12]
    }
    private func naturalPitch(_ degree: Int) -> Int {
        let d = max(-7, min(70, degree))
        let octave = Int(floor(Double(d) / 7))
        let index = d - octave * 7
        return min(108, max(21, (octave + 1) * 12 + [0,2,4,5,7,9,11][index]))
    }
    var body: some View {
        GeometryReader { geo in
            let startBeat = Double(bar) * meter.quarterBeats
            let barStart = startBeat * secondsPerBeat
            let barEnd = barStart + meter.quarterBeats * secondsPerBeat
            let visible = notes.filter { (21...108).contains($0.pitch) }
            let low = min(18, visible.map { degree($0.pitch) }.min() ?? 18)
            let high = max(38, visible.map { degree($0.pitch) }.max() ?? 38)
            let spacing = max(1.5, min(11, geo.size.height / CGFloat(high - low + 12)))
            let left: CGFloat = 66
            let right = max(left + 15, geo.size.width - 22)
            let first = min(right - 8, left + 18)
            let beatWidth = max(1, (right - first) / CGFloat(meter.quarterBeats))
            let y: (Int) -> CGFloat = { d in
                geo.size.height / 2 + (CGFloat(high + low) / 2 - CGFloat(d)) * spacing
            }
            let x: (Double) -> CGFloat = { seconds in
                first + CGFloat(max(0, seconds - barStart) / secondsPerBeat) * beatWidth
            }
            Canvas { context, size in
                func line(_ p1: CGPoint, _ p2: CGPoint, color: Color = .primary, width: CGFloat = 0.8) {
                    var path = Path(); path.move(to: p1); path.addLine(to: p2)
                    context.stroke(path, with: .color(color), lineWidth: width)
                }
                for d in [18,20,22,24,26,30,32,34,36,38] {
                    line(CGPoint(x: 0, y: y(d)), CGPoint(x: right, y: y(d)))
                }
                context.draw(Text("𝄞").font(.system(size: spacing * 7.5)), at: CGPoint(x: 20, y: y(32)))
                context.draw(Text("𝄢").font(.system(size: spacing * 6)), at: CGPoint(x: 20, y: y(24)))
                context.draw(Text(meter.rawValue).font(.system(size: max(10, spacing * 1.5), weight: .semibold)), at: CGPoint(x: 48, y: y(28)))
                for bx in [left, right] {
                    line(CGPoint(x: bx, y: y(38)), CGPoint(x: bx, y: y(18)), width: 1.5)
                }
                let pulse = meter == .sixEight ? 0.5 : 1.0
                for beat in stride(from: 0.0, to: meter.quarterBeats, by: pulse) {
                    let bx = first + CGFloat(beat) * beatWidth
                    line(CGPoint(x: bx, y: y(38)), CGPoint(x: bx, y: y(18)), color: .secondary.opacity(0.25), width: 0.6)
                    context.draw(Text(String(Int((beat / pulse).rounded()) + 1)).font(.caption2).foregroundColor(.secondary),
                                 at: CGPoint(x: bx, y: y(38) - spacing * 2.2))
                }
                if let previewBeat {
                    let px = min(right, max(left, first + CGFloat(previewBeat - startBeat) * beatWidth))
                    context.fill(Path(CGRect(x: px - 4, y: 0, width: 8, height: size.height)), with: .color(.blue.opacity(0.20)))
                    line(CGPoint(x: px, y: 0), CGPoint(x: px, y: size.height), color: .blue, width: 1.5)
                }
                if visible.isEmpty {
                    context.draw(Text("𝄻").font(.system(size: spacing * 4)), at: CGPoint(x: (left + right) / 2, y: y(34)))
                    context.draw(Text("𝄻").font(.system(size: spacing * 4)), at: CGPoint(x: (left + right) / 2, y: y(22)))
                }
                for n in visible {
                    let gx = x(n.start), d = degree(n.pitch), gy = y(d)
                    let selected = selectedID == n.id
                    let continuation = n.start < barStart - 0.000000001
                    let color: Color = selected ? .blue : (showHandColors ? (n.pitch < 60 ? .orange : .blue) : .primary)
                    let visibleEnd = min(barEnd, n.start + n.duration)
                    let length = max(0, (visibleEnd - max(barStart, n.start)) / secondsPerBeat)
                    let rhythmicValues = [0.125, 0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0]
                    let value = rhythmicValues.min { abs($0 - length) < abs($1 - length) } ?? 1
                    if selected {
                        let mark = CGRect(x: gx - spacing * 2.6, y: gy - spacing * 1.8, width: spacing * 5.2, height: spacing * 3.6)
                        context.fill(Path(roundedRect: mark, cornerRadius: spacing), with: .color(.blue.opacity(0.15)))
                    }
                    // A small timing line shows the actual hold, even when the note
                    // symbol is the closest conventional rhythmic value.
                    let holdX = max(gx + 1, min(right, x(visibleEnd)))
                    line(CGPoint(x: gx, y: gy + spacing * 1.5), CGPoint(x: holdX, y: gy + spacing * 1.5),
                         color: color.opacity(selected ? 0.8 : 0.2), width: selected ? 2 : 1)
                    func ledger(_ degree: Int) {
                        line(CGPoint(x: gx - spacing * 1.6, y: y(degree)), CGPoint(x: gx + spacing * 1.6, y: y(degree)))
                    }
                    if d == 28 { ledger(28) }
                    if d <= 16 { for l in stride(from: 16, through: d, by: -2) { ledger(l) } }
                    if d >= 40 { for l in stride(from: 40, through: d, by: 2) { ledger(l) } }
                    let accidents = [1:"♯", 3:"♭", 6:"♯", 8:"♭", 10:"♭"]
                    if let accidental = accidents[n.pitch % 12] {
                        context.draw(Text(accidental).font(.system(size: spacing * 2.7)).foregroundColor(color), at: CGPoint(x: gx - spacing * 2, y: gy))
                    }
                    let head = Path(ellipseIn: CGRect(x: gx - spacing * 1.05, y: gy - spacing * 0.73, width: spacing * 2.1, height: spacing * 1.46))
                    if value >= 2 || continuation { context.stroke(head, with: .color(color), lineWidth: 1.5) }
                    else { context.fill(head, with: .color(color)) }
                    if value < 4 {
                        let direction: CGFloat = n.pitch < 60 ? 1 : -1
                        let sx = gx - direction * spacing
                        let tip = gy + direction * spacing * 5
                        line(CGPoint(x: sx, y: gy), CGPoint(x: sx, y: tip), color: color, width: 1.2)
                        let flags = value <= 0.125 ? 3 : value <= 0.25 ? 2 : value <= 0.5 ? 1 : 0
                        for flag in 0..<flags {
                            let fy = tip - direction * CGFloat(flag) * spacing * 1.3
                            var curve = Path(); curve.move(to: CGPoint(x: sx, y: fy))
                            curve.addQuadCurve(to: CGPoint(x: sx + spacing * 1.5, y: fy - direction * spacing * 2),
                                               control: CGPoint(x: sx + spacing * 2, y: fy - direction * spacing))
                            context.stroke(curve, with: .color(color), lineWidth: 1.2)
                        }
                    }
                    if value == 1.5 || value == 3 {
                        context.fill(Path(ellipseIn: CGRect(x: gx + spacing * 1.6, y: gy - 1.5, width: 3, height: 3)), with: .color(color))
                    }
                    if continuation || n.start + n.duration > barEnd + 0.000000001 {
                        let endX = continuation ? gx - spacing * 1.4 : min(right - 2, gx + spacing * 2.8)
                        var tie = Path(); tie.move(to: CGPoint(x: gx, y: gy + spacing))
                        tie.addQuadCurve(to: CGPoint(x: endX, y: gy + spacing), control: CGPoint(x: (gx + endX) / 2, y: gy + spacing * 2.5))
                        context.stroke(tie, with: .color(color), lineWidth: 1)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { event in
                guard previewBeat == nil else { return }
                let point = event.location
                if adding {
                    let relative = Double((point.x - first) / beatWidth)
                    let last = max(0, floor((meter.quarterBeats - 0.000001) / grid))
                    let slot = min(last, max(0, (relative / grid).rounded()))
                    let d = Int((CGFloat(high + low) / 2 + (geo.size.height / 2 - point.y) / spacing).rounded())
                    onAdd(naturalPitch(d), barStart + slot * grid * secondsPerBeat)
                } else {
                    let near = visible.min { a, b in
                        hypot(Double(x(a.start) - point.x), Double(y(degree(a.pitch)) - point.y)) <
                        hypot(Double(x(b.start) - point.x), Double(y(degree(b.pitch)) - point.y))
                    }
                    if let near { onSelect(near.id) }
                }
            })
            .accessibilityLabel("Editable grand staff, bar \(bar + 1)")
            .accessibilityHint(adding ? "Tap to insert a note." : "Tap a note to select it; use the note picker for accessible selection.")
        }
    }
}

struct RecordingEditorView: View {
    let url: URL
    let onSave: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var midi: MIDIManager
    @State private var draft: MIDIRecordingEdit?
    @State private var loadedData: Data?
    @State private var revision = 0
    @State private var naming = false
    @State private var saveName = ""
    @State private var confirmingDiscard = false
    @State private var confirmingClose = false
    @State private var previewURL: URL?
    @State private var previousTempo: Double?
    private var isDraft: Bool { RecordingStore().isDraft(url) }
    private var previewing: Bool { previewURL != nil && midi.isPlaying }
    @State private var selectedID: UUID?
    @State private var undoStack: [MIDIRecordingEdit] = []
    @State private var error = ""
    @State private var message = ""
    @State private var grid: Double = 0.25
    @State private var bar = 0
    @State private var adding = false
    @State private var showRhythmSettings = false

    private var selectedNote: MIDIRecordingEdit.Note? { draft?.notes.first { $0.id == selectedID } }
    private func selectBar(_ index: Int) {
        guard let d = draft else { return }
        bar = min(max(0, index), d.measureCount - 1)
        if !d.notes(inMeasure: bar).contains(where: { $0.id == selectedID }) {
            selectedID = d.notes(inMeasure: bar).first?.id
        }
        adding = false
    }
    private func change(_ update: (inout MIDIRecordingEdit) -> Void) {
        guard var value = draft, !previewing else { return }
        undoStack.append(value)
        if undoStack.count > 30 { undoStack.removeFirst() }
        update(&value)
        draft = value
        revision += 1
        error = ""; message = ""
        if bar >= value.measureCount { selectBar(value.measureCount - 1) }
    }
    private func editNote(_ update: (inout MIDIRecordingEdit.Note) -> Void) {
        change { d in
            guard let index = d.notes.firstIndex(where: { $0.id == selectedID }) else { return }
            update(&d.notes[index])
        }
    }
    private func insert(pitch: Int, at start: Double) {
        guard let d = draft else { return }
        let n = MIDIRecordingEdit.Note(pitch: pitch, channel: selectedNote?.channel ?? 0,
            velocity: selectedNote?.velocity ?? 75, start: start, duration: grid * d.secondsPerBeat)
        change { $0.notes.append(n) }
        selectedID = n.id
        adding = false
    }
    private func selectPitch(_ pitch: Int) {
        guard let d = draft else { return }
        if adding { insert(pitch: pitch, at: Double(bar) * d.secondsPerMeasure) }
        else if selectedNote != nil { editNote { $0.pitch = pitch } }
    }
    private func cleanup(all: Bool) {
        guard var value = draft else { return }
        do {
            let result = try value.clean(grid: grid, measure: all ? nil : bar)
            change { $0 = value }
            message = "\(result.changed) notes aligned" + (result.skipped > 0 ? " · \(result.skipped) left unchanged to avoid overlap" : "")
        } catch { self.error = error.localizedDescription }
    }
    private func undo() {
        guard !previewing, let old = undoStack.popLast() else { return }
        draft = old
        revision += 1
        selectBar(bar)
        error = ""; message = "Undone"
    }
    private func performanceData() throws -> Data {
        if let draft { return try draft.encode() }
        guard let loadedData else { throw MIDIRecordingEdit.EditError.unsupported }
        return loadedData
    }
    private func persistWorkingDraft() throws {
        if isDraft, draft != nil { try RecordingStore().updateDraft(try performanceData()) }
    }
    private func close() {
        stopPreview()
        do {
            try persistWorkingDraft()
            if !isDraft && !undoStack.isEmpty { confirmingClose = true }
            else { dismiss() }
        } catch {
            self.error = error.localizedDescription
            confirmingClose = true
        }
    }
    private func discard() {
        stopPreview()
        do {
            if isDraft { try RecordingStore().discardDraft() }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func promptName() {
        stopPreview()
        if isDraft {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm"
            saveName = "My performance " + f.string(from: Date())
        } else { saveName = RecordingStore().title(for: url) + " - edited" }
        naming = true
    }
    private func save() {
        guard !saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        stopPreview()
        do {
            let data = try performanceData()
            let output = try RecordingStore().save(data, title: saveName)
            // Delete only the temporary draft, never a previously saved recording.
            if isDraft { try? RecordingStore().discardDraft() }
            dismiss()
            onSave(output)
        } catch { self.error = error.localizedDescription }
    }
    private func startPreview() {
        stopPreview()
        do {
            let preview = FileManager.default.temporaryDirectory.appendingPathComponent("PianoMentor-preview-" + UUID().uuidString).appendingPathExtension("mid")
            try performanceData().write(to: preview, options: [.withoutOverwriting])
            previousTempo = midi.songTempo
            midi.songTempo = 1
            previewURL = preview
            bar = 0
            midi.playSong(preview, countIn: false)
            if !midi.isPlaying {
                self.error = midi.status
                stopPreview()
            }
        } catch { self.error = error.localizedDescription }
    }
    private func stopPreview() {
        guard let preview = previewURL else { return }
        previewURL = nil
        midi.stopPlayback()
        if let tempo = previousTempo { midi.songTempo = tempo }
        previousTempo = nil
        try? FileManager.default.removeItem(at: preview)
    }
    private func durationLabel(_ beats: Double) -> String {
        switch beats { case 0.25: return "1/16"; case 0.5: return "1/8"; case 1: return "1/4"; case 2: return "1/2"; default: return "1/1" }
    }
    private func rhythmPicker() -> some View {
        Picker("Rhythm grid", selection: $grid) {
            ForEach([0.25, 0.5, 1.0, 2.0], id: \.self) { Text(durationLabel($0)).tag($0) }
        }.pickerStyle(.segmented)
    }

    private func editor(_ d: MIDIRecordingEdit, size: CGSize) -> some View {
        let compact = size.height < 630
        let inBar = d.notes(inMeasure: bar)
        return VStack(spacing: compact ? 4 : 9) {
            HStack {
                Button { selectBar(bar - 1) } label: { Image(systemName: "chevron.left").frame(minWidth: 32, minHeight: 32) }.disabled(bar == 0 || previewing)
                Text("Bar \(bar + 1) of \(d.measureCount)").font(.headline).monospacedDigit()
                Button { selectBar(bar + 1) } label: { Image(systemName: "chevron.right").frame(minWidth: 32, minHeight: 32) }.disabled(bar + 1 >= d.measureCount || previewing)
                Spacer()
                Button { if previewing { stopPreview() } else { startPreview() } } label: {
                    Label(previewing ? "Stop" : "Replay", systemImage: previewing ? "stop.fill" : "play.fill")
                }.tint(.blue)
                Button { adding.toggle() } label: { Label(adding ? "Tap staff" : "Add note", systemImage: adding ? "plus.circle.fill" : "plus.circle") }
                    .tint(adding ? .orange : .accentColor).disabled(previewing)
                Button { undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(undoStack.isEmpty || previewing)
                Menu {
                    Button("Clean this bar") { cleanup(all: false) }
                    Button("Clean entire recording") { cleanup(all: true) }
                } label: { Label("Auto clean", systemImage: "wand.and.stars") }.disabled(previewing)
            }.buttonStyle(.bordered).font(compact ? .caption : .subheadline)
            HStack {
                Text(RecordingStore().title(for: url)).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                Text("\(d.notes.count) notes · \(d.sustainCount) pedal events").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("\(Int(d.bpm.rounded())) BPM · \(d.meter.rawValue)") { showRhythmSettings = true }
                    .popover(isPresented: $showRhythmSettings) {
                        VStack(alignment: .leading, spacing: 14) {
                            Stepper("Beat reference: \(Int(d.bpm.rounded())) BPM", value: Binding(get: { draft?.bpm ?? d.bpm }, set: { v in change { $0.bpm = v }; selectBar(bar) }), in: 30...300, step: 1)
                            Picker("Meter", selection: Binding(get: { draft?.meter ?? d.meter }, set: { v in change { $0.meter = v }; selectBar(bar) })) {
                                ForEach(MIDIRecording.Meter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.segmented)
                            Text("Set the beat grid to match how you played. This does not change the original performance speed.").font(.caption)
                        }.padding().presentationCompactAdaptation(.popover)
                    }
                rhythmPicker().frame(maxWidth: 300)
            }.font(.caption).disabled(previewing)
            RecordingMeasureStaff(notes: inBar, selectedID: selectedID, bar: bar, secondsPerBeat: d.secondsPerBeat, meter: d.meter,
                                  grid: grid, adding: adding, previewBeat: previewing ? midi.scorePlayheadBeat : nil,
                                  onSelect: { selectedID = $0 }, onAdd: { insert(pitch: $0, at: $1) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 130)
                .layoutPriority(1)
            if previewing {
                Text("Replaying your recording · tap Stop to continue editing").font(.caption).foregroundStyle(.secondary)
            } else if let n = selectedNote {
                VStack(spacing: 5) {
                    HStack {
                        Menu {
                            ForEach(inBar.sorted { $0.start == $1.start ? $0.pitch < $1.pitch : $0.start < $1.start }) { note in
                                Button { selectedID = note.id } label: {
                                    Text("\(note.name) · beat \(note.start / d.secondsPerBeat + 1, specifier: "%.2f")")
                                }
                            }
                        } label: { Label(n.name, systemImage: "music.note").font(.headline) }
                        Stepper("Pitch", value: Binding(get: { n.pitch }, set: { v in editNote { $0.pitch = v } }), in: 0...127).labelsHidden()
                        Spacer()
                        Button(role: .destructive) {
                            change { $0.notes.removeAll { $0.id == selectedID } }; selectBar(bar)
                        } label: { Label("Delete note", systemImage: "trash") }.buttonStyle(.bordered)
                        Text("Attack").font(.caption)
                        Slider(value: Binding(get: { Double(n.velocity) }, set: { v in editNote { $0.velocity = Int(v.rounded()) } }), in: 1...127, step: 1)
                            .frame(maxWidth: 145).accessibilityLabel("Attack velocity")
                        Text("\(n.velocity)").font(.caption.monospacedDigit())
                    }
                    HStack {
                        Stepper(value: Binding(get: { n.start / d.secondsPerBeat }, set: { v in
                            editNote { $0.start = max(0, v * d.secondsPerBeat) }
                            selectBar(d.measureIndex(at: max(0, v * d.secondsPerBeat)))
                        }), in: 0...max(100_000, n.start / d.secondsPerBeat + 4), step: grid) {
                            Text("Start \(n.start / d.secondsPerBeat + 1, specifier: "%.2f")")
                        }
                        Stepper(value: Binding(get: { n.duration / d.secondsPerBeat }, set: { v in editNote { $0.duration = max(0.01, v * d.secondsPerBeat) } }),
                                in: 0...max(100_000, n.duration / d.secondsPerBeat + 4), step: grid) {
                            Text("Hold \(n.duration / d.secondsPerBeat, specifier: "%.2f")")
                        }
                        ForEach([0.25, 0.5, 1.0, 2.0, 4.0], id: \.self) { length in
                            Button(durationLabel(length)) { editNote { $0.duration = length * d.secondsPerBeat } }
                                .buttonStyle(.bordered)
                        }
                    }
                }.font(compact ? .caption2 : .caption)
            } else {
                Text(adding ? "Tap the staff to place a note." : "Tap a note or Add note to edit this bar.").font(.caption)
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            else if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            else { Text(adding ? "Tap the staff or a piano key to insert a note." : "Tap a note; the keyboard changes its pitch. Auto clean aligns starts and holds to your grid.").font(.caption).foregroundStyle(.secondary) }
            KeyboardRangeBar()
            KeyboardView(activeNotes: previewing ? midi.playbackNotes : Set(selectedNote.map { [$0.pitch] } ?? []),
                         onDown: { pitch, _ in if !previewing { selectPitch(pitch) } },
                         followNotes: previewing ? midi.playbackNotes : Set(selectedNote.map { [$0.pitch] } ?? []))
                .frame(height: max(60, min(145, size.height * 0.20)))
        }.padding(compact ? 8 : 14)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let d = draft {
                    GeometryReader { geo in
                        if geo.size.width >= 650 {
                            editor(d, size: geo.size)
                        } else {
                            ScrollView(.vertical) {
                                ScrollView(.horizontal) {
                                    editor(d, size: CGSize(width: 720, height: max(540, geo.size.height - 12)))
                                        .frame(width: 720, height: max(540, geo.size.height - 12))
                                }
                            }
                        }
                    }
                } else if !error.isEmpty {
                    VStack(spacing: 14) {
                        ContentUnavailableView("Cannot edit this recording", systemImage: "exclamationmark.triangle", description: Text(error))
                        if loadedData != nil {
                            Button(previewing ? "Stop" : "Replay original") { if previewing { stopPreview() } else { startPreview() } }
                                .buttonStyle(.bordered)
                        }
                    }
                } else { ProgressView("Opening recording…") }
            }
            .navigationTitle("Recording Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { close() } }
                if isDraft {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .destructive) { confirmingDiscard = true } label: { Label("Discard draft", systemImage: "trash") }
                            .disabled(previewing)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save As") { promptName() }.disabled(loadedData == nil)
                }
            }
            .alert("Save recording as", isPresented: $naming) {
                TextField("Recording name", text: $saveName)
                Button("Save") { save() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Save a named MIDI file in Music Library → My Recordings.") }
            .confirmationDialog("Discard unsaved recording?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) { discard() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This deletes the temporary recording and its edits. Saved recordings are unchanged.") }
            .alert(isDraft ? "Keep last valid draft?" : "Close without saving edits?", isPresented: $confirmingClose) {
                Button("Keep editing", role: .cancel) {}
                Button("Close without these edits", role: .destructive) { dismiss() }
            } message: { Text(isDraft ? "The latest edits could not be saved. The previous valid draft remains recoverable." : "Your original saved recording remains unchanged.") }
            .task {
                do {
                    let data = try Data(contentsOf: url)
                    loadedData = data
                    let parsed = try MIDIRecordingEdit(data: data)
                    draft = parsed
                    selectedID = parsed.notes(inMeasure: 0).first?.id
                } catch { self.error = error.localizedDescription }
            }
            .task(id: revision) {
                guard revision > 0, isDraft else { return }
                do {
                    try await Task.sleep(nanoseconds: 300_000_000)
                    if !Task.isCancelled { try persistWorkingDraft() }
                } catch { /* Invalid/overlapping edits remain in memory; Close and Save validate explicitly. */ }
            }
            .onChange(of: midi.scorePlayheadBeat) { _, beat in
                if previewing, let d = draft { bar = min(d.measureCount - 1, max(0, Int(beat / d.meter.quarterBeats))) }
            }
            .onChange(of: midi.isPlaying) { _, playing in
                if !playing && previewURL != nil { stopPreview() }
            }
            .onDisappear { stopPreview() }
        }
    }
}
