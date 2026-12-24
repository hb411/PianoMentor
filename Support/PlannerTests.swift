import Foundation
#if canImport(AudioToolbox)
import AudioToolbox
#endif

@main struct PlannerTests {
    static func main() {
        typealias Note = MechanicalPlanner.Note
        typealias Pedal = MechanicalPlanner.Pedal
        func note(_ start: Double, _ end: Double, _ pitch: UInt8, _ channel: UInt8 = 0) -> Note {
            Note(start: start, end: end, pitch: pitch, velocity: 90, channel: channel)
        }
        func plan(_ notes: [Note], _ pedals: [Pedal] = [], speed: Double = 1, includePedal: Bool = true) -> MechanicalPlanner.Plan {
            MechanicalPlanner.build(notes: notes, pedals: pedals, speed: speed, minimumHold: 0.35,
                                    releaseGap: 0.045, fixedVelocity: false, includePedal: includePedal)
        }
        func close(_ a: Double, _ b: Double) { precondition(abs(a-b) < 0.000001, "\(a) vs \(b)") }
        let short = plan([note(0, 0.08, 60), note(0.15, 0.23, 64)])
        precondition(short.events.filter { $0.3 == 0x90 }.count == 2)
        close(short.events.first { $0.3 == 0x80 && $0.1 == 60 }!.0, 0.35)
        precondition(short.extended == 2)
        let overlap = plan([note(0, 0.8, 60), note(0.25, 0.5, 60, 1)])
        close(overlap.events[1].0, 0.205)
        precondition(overlap.events[1].3 == 0x80 && overlap.events[2].3 == 0x90)
        precondition(overlap.shortened == 1 && overlap.constrained == 1)
        let unison = plan([note(0, 0.5, 60), note(0, 0.7, 60, 1), note(0, 0.25, 64)])
        precondition(unison.coalesced == 1 && unison.events.filter { $0.3 == 0x90 }.count == 2)
        close(unison.events.last!.0, 0.7)
        let dense = plan([note(0, 0.1, 60), note(0.012, 0.1, 60)])
        close(dense.events[1].0, 0.008)
        let pedal = [Pedal(time: 0, value: 127, channel: 0), Pedal(time: 0.1, value: 127, channel: 1), Pedal(time: 0.2, value: 0, channel: 0), Pedal(time: 0.3, value: 0, channel: 1)]
        let p = plan([note(0, 1, 48)], pedal).events.filter { $0.3 == 0xB0 }
        precondition(p.count == 2 && p[0].2 == 127 && p[1].2 == 0)
        close(p[1].0, 0.3)
        precondition(plan([note(0, 1, 48)], pedal, includePedal: false).events.allSatisfy { $0.3 != 0xB0 })
        let slow = plan([note(0.5, 1, 48)], speed: 0.5)
        close(slow.events[0].0, 1); close(slow.events[1].0, 2)
        let bars = ScoreTiming.measureStarts(meters: [.init(beat: 0, numerator: 4, denominator: 4), .init(beat: 8, numerator: 6, denominator: 8)], through: 14)
        precondition(bars == [0,4,8,11,14])
        precondition(ScoreTiming.halfMeasureGuides(measures: bars, meters: [.init(beat: 0, numerator: 4, denominator: 4), .init(beat: 8, numerator: 6, denominator: 8)], through: 14) == [2,6])
        let bass = MechanicalPlanner.build(notes: [note(0, 2, 60), note(2, 4, 60)], pedals: [], speed: 1,
            minimumHold: 0.35, releaseGap: 0.18, fixedVelocity: false, includePedal: true)
        precondition(bass.events.count == 4)
        close(bass.events[0].0, 0); close(bass.events[1].0, 1.82); close(bass.events[2].0, 2); close(bass.events[3].0, 4)
        let bassLimits = ScoreTiming.physicalLimits(events: bass.events, hold: 0.35, gap: 0.18)
        close(bassLimits[2]!, 0.18)
        let assisted = ScoreTiming.assistedPedal(boundaries: [0,4,8], end: 12, speed: 1)
        precondition(assisted.count == 6 && assisted.first?.value == 127 && assisted.last?.value == 0)
        close(assisted[0].time, 0.1); close(assisted[1].time, 3.9)
        close(ScoreTiming.consume(remaining: 1, elapsed: 0.25, rate: ScoreTiming.rate(tempo: 2, reference: 1)), 0.5)
        close(ScoreTiming.consume(remaining: 0.1, elapsed: 0.2, rate: 1), 0)
        let limits = ScoreTiming.physicalLimits(events: overlap.events, hold: 0.35, gap: 0.045)
        close(limits[1]!, 0.205); close(limits[2]!, 0.045); close(limits[3]!, 0.35)
        let recording = MIDIRecording.encode([
            .init(seconds: 0, status: 0x90, data1: 60, data2: 90),
            .init(seconds: 0.25, status: 0x80, data1: 60, data2: 0),
            .init(seconds: 0.5, status: 0x91, data1: 64, data2: 75)
        ])
        precondition(Array(recording.prefix(14)) == [0x4D,0x54,0x68,0x64,0,0,0,6,0,0,0,1,1,0xF4])
        // VLQ 250 ms = 0x81, 0x7A; the final held note is released before EOT.
        precondition(recording.range(of: Data([0x81,0x7A,0x80,60,0])) != nil)
        precondition(recording.suffix(8) == Data([0,0x81,64,0,0,0xFF,0x2F,0]))
        #if canImport(AudioToolbox)
        if CommandLine.arguments.count > 1 { verifyBundledBach(CommandLine.arguments[1]) }
        #endif
        do {
            let original = MIDIRecording.encode([
                .init(seconds: 0, status: 0xB0, data1: 64, data2: 90),
                .init(seconds: 0.125, status: 0x90, data1: 60, data2: 80),
                .init(seconds: 0.25, status: 0x80, data1: 60, data2: 32),
                .init(seconds: 0.3, status: 0x90, data1: 62, data2: 70),
                .init(seconds: 0.4, status: 0x80, data1: 62, data2: 0),
                .init(seconds: 0.8, status: 0xB0, data1: 64, data2: 0)
            ], endTime: 1.0)
            var edit = try MIDIRecordingEdit(data: original)
            precondition(edit.notes.count == 2 && edit.sustainCount == 2)
            close(edit.notes[0].duration, 0.125)
            edit.notes[0].velocity = 65
            edit.notes[0].duration = 0.25
            edit.notes.removeLast()
            edit.notes.append(.init(pitch: 67, start: 0.5, duration: 0.25))
            let result = try MIDIRecordingEdit(data: edit.encode())
            precondition(result.notes.count == 2 && result.notes[1].pitch == 67)
            precondition(result.notes[0].velocity == 65 && result.notes[0].releaseVelocity == 32)
            close(result.notes[0].duration, 0.25)
            close(result.notes[1].start, 0.5)
            precondition(result.controllerEvents == edit.controllerEvents)
            close(result.endTime, 1)
            edit.bpm = 90
            let slowerGrid = try MIDIRecordingEdit(data: edit.encode())
            precondition(abs(slowerGrid.bpm - 90) < 0.01)
            precondition(abs(slowerGrid.notes[0].start - 0.125) < 0.002)
            precondition(abs(slowerGrid.controllerEvents[1].seconds - 0.8) < 0.002)
            // Exact beat lengths can adjoin on the same pitch, including newly inserted notes.
            var repeated = try MIDIRecordingEdit(data: original)
            repeated.notes.removeAll()
            repeated.notes.append(.init(pitch: 60, start: 0, duration: 0.25))
            repeated.notes.append(.init(pitch: 60, start: 0.25, duration: 0.25))
            let adjacent = try MIDIRecordingEdit(data: repeated.encode())
            precondition(adjacent.notes.count == 2 && adjacent.notes.allSatisfy { $0.pitch == 60 })
            close(adjacent.notes[0].duration, 0.25)
            close(adjacent.notes[1].start, 0.25)
            precondition(adjacent.controllerEvents == repeated.controllerEvents)
            var attached = try MIDIRecordingEdit(data: original)
            attached.notes.append(.init(pitch: 60, start: 0, duration: 0.125))
            let nextOriginal = try MIDIRecordingEdit(data: attached.encode())
            precondition(nextOriginal.notes.count == 3)
            close(nextOriginal.notes[1].start, 0.125)
            precondition(nextOriginal.notes[1].releaseVelocity == 32)
            precondition(nextOriginal.controllerEvents == attached.controllerEvents)
            // Bar projection and optional cleanup preserve recorded pitches, velocities and pedal events.
            let roughData = MIDIRecording.encode([
                .init(seconds: 0.0, status: 0xB0, data1: 64, data2: 90),
                .init(seconds: 0.14, status: 0x90, data1: 60, data2: 72),
                .init(seconds: 0.27, status: 0x80, data1: 60, data2: 20),
                .init(seconds: 1.91, status: 0x90, data1: 64, data2: 65),
                .init(seconds: 2.12, status: 0x80, data1: 64, data2: 0),
                .init(seconds: 2.18, status: 0x90, data1: 67, data2: 88),
                .init(seconds: 2.42, status: 0x80, data1: 67, data2: 0),
                .init(seconds: 2.5, status: 0xB0, data1: 64, data2: 0)
            ], endTime: 3)
            var rough = try MIDIRecordingEdit(data: roughData)
            precondition(rough.measureCount == 2 && rough.notes(inMeasure: 0).count == 2 && rough.notes(inMeasure: 1).count == 2)
            let savedControllers = rough.controllerEvents
            let lastStart = rough.notes[2].start
            let cleanedBar = try rough.clean(grid: 0.25, measure: 0)
            precondition(cleanedBar.changed == 2 && cleanedBar.skipped == 0)
            close(rough.notes[0].start, 0.125)
            close(rough.notes[0].duration, 0.125)
            close(rough.notes[2].start, lastStart)
            let cleanedAll = try rough.clean(grid: 0.25)
            precondition(cleanedAll.changed == 1 && cleanedAll.skipped == 0)
            let cleanedFile = try MIDIRecordingEdit(data: rough.encode())
            precondition(cleanedFile.notes.map { $0.pitch } == [60,64,67])
            precondition(cleanedFile.notes.map { $0.velocity } == [72,65,88])
            precondition(cleanedFile.controllerEvents == savedControllers)
            rough.meter = .threeFour
            let triple = try MIDIRecordingEdit(data: rough.encode())
            precondition(triple.meter == .threeFour && triple.measureCount == 2)
            close(triple.notes[0].start, rough.notes[0].start)
            precondition(triple.controllerEvents == savedControllers)
            rough.meter = .sixEight
            let compound = try MIDIRecordingEdit(data: rough.encode())
            precondition(compound.meter == .sixEight && compound.measureCount == 2)
            var tight = try MIDIRecordingEdit(data: original)
            tight.notes.removeAll()
            tight.notes.append(.init(pitch: 60, start: 0.01, duration: 0.04))
            tight.notes.append(.init(pitch: 60, start: 0.06, duration: 0.04))
            let tightResult = try tight.clean(grid: 0.5)
            precondition(tightResult.skipped == 2 && tightResult.changed == 0)
            let tightRoundTrip = try MIDIRecordingEdit(data: tight.encode())
            precondition(tightRoundTrip.notes.count == 2)
            edit.notes.append(.init(pitch: 60, start: 0.2, duration: 0.2))
            do { _ = try edit.encode(); fatalError("Overlapping note accepted") } catch MIDIRecordingEdit.EditError.overlap {}
            do { _ = try MIDIRecordingEdit(data: Data([0,1,2])); fatalError("Invalid file accepted") } catch MIDIRecordingEdit.EditError.unsupported {}
            // The recording studio must never mix an unsaved performance into the library.
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("recording-studio-test-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = RecordingStore(root: root)
            try FileManager.default.createDirectory(at: store.regularLibrary, withIntermediateDirectories: true)
            let legacy = store.regularLibrary.appendingPathComponent("MIDI recording earlier.mid")
            let imported = store.regularLibrary.appendingPathComponent("Imported piece.mid")
            try original.write(to: legacy)
            try original.write(to: imported)
            precondition(store.isSavedRecording(legacy) && !store.isSavedRecording(imported))
            precondition(store.savedRecordings().map { $0.standardizedFileURL.path } == [legacy.standardizedFileURL.path],
                         "Expected only the earlier recording; found \(store.savedRecordings().map { $0.path })")
            // Exercise a different directory URL representation and reject symlinks and directories.
            let alias = root.appendingPathComponent("Library alias", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: store.regularLibrary)
            let aliasedLegacy = alias.appendingPathComponent(legacy.lastPathComponent)
            precondition(store.isSavedRecording(aliasedLegacy), "Alias should identify the same recording directory")
            let linkedImport = store.regularLibrary.appendingPathComponent("MIDI recording linked.mid")
            try FileManager.default.createSymbolicLink(at: linkedImport, withDestinationURL: imported)
            let directoryEntry = store.regularLibrary.appendingPathComponent("MIDI recording folder.mid", isDirectory: true)
            try FileManager.default.createDirectory(at: directoryEntry, withIntermediateDirectories: false)
            precondition(!store.isSavedRecording(linkedImport) && !store.isSavedRecording(directoryEntry))
            precondition(store.savedRecordings().map { $0.standardizedFileURL.path } == [legacy.standardizedFileURL.path])
            let captured = try store.capture(original)
            precondition(store.hasDraft && store.isDraft(captured) && !store.isSavedRecording(captured))
            precondition(store.savedRecordings().map { $0.standardizedFileURL.path } == [legacy.standardizedFileURL.path],
                         "Expected only the earlier recording; found \(store.savedRecordings().map { $0.path })")
            do { _ = try store.capture(original); fatalError("Existing draft overwritten") } catch MIDIRecordingEdit.EditError.unsupported {}
            let originalBytes = try Data(contentsOf: store.originalDraft)
            precondition(originalBytes == original)
            let editedBytes = try rough.encode()
            try store.updateDraft(editedBytes)
            let recovered = RecordingStore(root: root)
            precondition(recovered.currentDraft == store.workingDraft)
            let recoveredData = try Data(contentsOf: recovered.currentDraft)
            precondition(recoveredData == editedBytes)
            let firstSaved = try recovered.save(editedBytes, title: "Lukas's performance")
            let secondSaved = try recovered.save(original, title: "Lukas's performance")
            precondition(firstSaved != secondSaved && store.title(for: firstSaved) == "Lukas's performance")
            precondition(store.isSavedRecording(firstSaved) && store.savedRecordings().count == 3)
            let sanitized = try store.save(original, title: "../A/B")
            precondition(sanitized.deletingLastPathComponent().standardizedFileURL.path == store.savedFolder.standardizedFileURL.path)
            do { _ = try store.save(original, title: "  "); fatalError("Blank recording name accepted") } catch MIDIRecordingEdit.EditError.invalidNote {}
            try store.discardDraft()
            precondition(!store.hasDraft && !FileManager.default.fileExists(atPath: store.workingDraft.path))
            let persistedEdit = try Data(contentsOf: firstSaved)
            let oldRecording = try Data(contentsOf: legacy)
            let oldImport = try Data(contentsOf: imported)
            precondition(persistedEdit == editedBytes && oldRecording == original && oldImport == original)
            precondition(store.savedRecordings().count == 4)
        } catch { fatalError("Recording editor regression: \(error)") }
        print("MIDI recording export and editing tests passed")
        print("Mechanical planner tests passed: short notes, repeated pitch, unison, fast repetition, sustain and tempo")
    }
    #if canImport(AudioToolbox)
    static func verifyBundledBach(_ path: String) {
        let data = try! Data(contentsOf: URL(fileURLWithPath: path))
        precondition(ScoreTiming.meters(in: data) == [.init(beat: 0, numerator: 4, denominator: 4)])
        var sequence: MusicSequence?
        precondition(NewMusicSequence(&sequence) == noErr)
        guard let sequence else { fatalError("Cannot create sequence") }
        defer { DisposeMusicSequence(sequence) }
        precondition(MusicSequenceFileLoad(sequence, URL(fileURLWithPath: path) as CFURL, .midiType, []) == noErr)
        var count: UInt32 = 0
        precondition(MusicSequenceGetTrackCount(sequence, &count) == noErr)
        var notes: [MechanicalPlanner.Note] = []
        for index in 0..<count {
            var track: MusicTrack?
            precondition(MusicSequenceGetIndTrack(sequence, index, &track) == noErr)
            guard let track else { fatalError("Missing track") }
            var iterator: MusicEventIterator?
            precondition(NewMusicEventIterator(track, &iterator) == noErr)
            guard let iterator else { fatalError("Missing iterator") }
            defer { DisposeMusicEventIterator(iterator) }
            var hasEvent: DarwinBoolean = false
            MusicEventIteratorHasCurrentEvent(iterator, &hasEvent)
            while hasEvent.boolValue {
                var beat: MusicTimeStamp = 0
                var type: MusicEventType = 0
                var data: UnsafeRawPointer?
                var size: UInt32 = 0
                MusicEventIteratorGetEventInfo(iterator, &beat, &type, &data, &size)
                if type == kMusicEventType_MIDINoteMessage, let data, size >= UInt32(MemoryLayout<MIDINoteMessage>.size) {
                    let n = data.load(as: MIDINoteMessage.self)
                    var start = 0.0, end = 0.0
                    precondition(MusicSequenceGetSecondsForBeats(sequence, beat, &start) == noErr)
                    precondition(MusicSequenceGetSecondsForBeats(sequence, beat + Double(n.duration), &end) == noErr)
                    if n.velocity > 0 && end > start { notes.append(.init(start: start, end: end, pitch: n.note, velocity: n.velocity, channel: n.channel)) }
                }
                MusicEventIteratorNextEvent(iterator)
                MusicEventIteratorHasCurrentEvent(iterator, &hasEvent)
            }
        }
        // Independent SMF inspection established these counts in the original file.
        print("Bach AudioToolbox import: \(notes.count) attacks / \(Set(notes.map { $0.pitch }).count) pitches")
        precondition(notes.count == 549 && Set(notes.map { $0.pitch }).count == 32, "AudioToolbox import dropped Bach notes")
        let plan = MechanicalPlanner.build(notes: notes, pedals: [], speed: 1, minimumHold: 0.35, releaseGap: 0.045, fixedVelocity: false, includePedal: true)
        var held: Set<UInt8> = []
        var previousRelease: [UInt8: Double] = [:]
        var attacks = 0
        for event in plan.events {
            if event.3 == 0x90 {
                precondition(held.insert(event.1).inserted, "Overlapping physical key")
                if let release = previousRelease[event.1] { precondition(event.0 > release) }
                attacks += 1
            } else if event.3 == 0x80 {
                precondition(held.remove(event.1) != nil)
                previousRelease[event.1] = event.0
            }
        }
        precondition(attacks == 549 && held.isEmpty)
        print("Bach acoustic planner: all 549 attacks and releases validated")
    }
    #endif

}
