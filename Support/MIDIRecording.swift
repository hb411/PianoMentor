import Foundation

// Standard MIDI format 0, 500 PPQN and 120 BPM => one tick per millisecond.
// This records the incoming performance, not a Yamaha proprietary song catalogue.
struct MIDIRecording {
    struct Event: Equatable {
        let seconds: Double
        let status: UInt8
        let data1: UInt8
        let data2: UInt8
    }
    enum Meter: String, CaseIterable, Hashable {
        case twoFour = "2/4", threeFour = "3/4", fourFour = "4/4", sixEight = "6/8"
        var numerator: Int {
            switch self { case .twoFour: return 2; case .threeFour: return 3; case .fourFour: return 4; case .sixEight: return 6 }
        }
        var denominatorPower: Int { self == .sixEight ? 3 : 2 }
        var quarterBeats: Double { Double(numerator) * 4 / Double(1 << denominatorPower) }
    }
    static func encode(_ events: [Event], endTime: Double? = nil, tempoBPM: Double = 120, meter: Meter = .fourFour) -> Data {
        func big(_ value: UInt32) -> [UInt8] {
            [UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
        }
        func vlq(_ value: UInt32) -> [UInt8] {
            var v = min(value, 0x0FFFFFFF)
            var bytes = [UInt8(v & 0x7F)]
            v >>= 7
            while v != 0 { bytes.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            return bytes
        }
        let sorted = events.enumerated().filter { $0.element.seconds.isFinite && $0.element.seconds >= 0 }.sorted {
            $0.element.seconds == $1.element.seconds ? $0.offset < $1.offset : $0.element.seconds < $1.element.seconds
        }
        let bpm = tempoBPM.isFinite ? min(300, max(30, tempoBPM)) : 120
        let tempo = UInt32((60_000_000 / bpm).rounded())
        let ticksPerSecond = 500_000_000 / Double(tempo)
        var track: [UInt8] = [0, 0xFF, 0x51, 0x03, UInt8(truncatingIfNeeded: tempo >> 16), UInt8(truncatingIfNeeded: tempo >> 8), UInt8(truncatingIfNeeded: tempo)]
        if meter != .fourFour {
            track += [0, 0xFF, 0x58, 4, UInt8(meter.numerator), UInt8(meter.denominatorPower), meter == .sixEight ? 36 : 24, 8]
        }
        var previous: UInt32 = 0
        var held: Set<UInt16> = []
        var pedalChannels: Set<UInt8> = []
        for item in sorted {
            let event = item.element
            let kind = event.status & 0xF0
            guard (kind >= 0x80 && kind <= 0xE0), event.data1 < 128, event.data2 < 128 else { continue }
            let ms = UInt32(min(Double(0x0FFFFFFF), (event.seconds * ticksPerSecond).rounded()))
            track += vlq(ms - previous) + [event.status, event.data1]
            if kind != 0xC0 && kind != 0xD0 { track.append(event.data2) }
            previous = ms
            let key = UInt16(event.status & 0x0F) << 8 | UInt16(event.data1)
            if kind == 0x90 && event.data2 > 0 { held.insert(key) }
            else if kind == 0x80 || kind == 0x90 { held.remove(key) }
            else if kind == 0xB0 && event.data1 == 64 {
                if event.data2 > 0 { pedalChannels.insert(event.status & 0x0F) }
                else { pedalChannels.remove(event.status & 0x0F) }
            } else if kind == 0xB0 && (event.data1 == 120 || event.data1 == 123) {
                held = held.filter { UInt8($0 >> 8) != (event.status & 0x0F) }
            }
        }
        // Stop cannot leave a hanging note/pedal in an exported song.
        // If stopped with a note held, preserve the time until the user pressed Save.
        let stopTick = endTime.flatMap { $0.isFinite && $0 >= 0 ? UInt32(min(Double(0x0FFFFFFF), ($0 * ticksPerSecond).rounded())) : nil } ?? previous
        var delta = max(previous, stopTick) - previous
        for key in held.sorted() {
            track += vlq(delta) + [0x80 | UInt8(key >> 8), UInt8(key & 0xFF), 0]
            delta = 0
        }
        for channel in pedalChannels.sorted() {
            track += vlq(delta) + [0xB0 | channel, 64, 0]
            delta = 0
        }
        track += vlq(delta) + [0xFF, 0x2F, 0]
        var header: [UInt8] = [0x4D,0x54,0x68,0x64,0,0,0,6,0,0,0,1,1,0xF4,0x4D,0x54,0x72,0x6B]
        header += big(UInt32(track.count))
        header += track
        return Data(header)
    }
}


// Non-destructive editor for files written by MIDIRecording, not arbitrary SMFs.
struct MIDIRecordingEdit {
    enum EditError: LocalizedError {
        case unsupported, invalidNote, overlap
        var errorDescription: String? {
            switch self {
            case .unsupported: return "This recording contains an unsupported or ambiguous MIDI event. The original is unchanged."
            case .invalidNote: return "Choose a valid pitch, attack, start time and positive duration."
            case .overlap: return "Two notes of the same pitch and MIDI channel overlap. Shorten or move one of them."
            }
        }
    }
    struct Note: Identifiable {
        var id = UUID()
        var pitch: Int
        var channel: Int
        var velocity: Int
        var releaseVelocity: Int = 0
        var start: Double
        var duration: Double
        fileprivate var attackOrder: Int = Int.max - 1
        fileprivate var releaseOrder: Int = Int.max
        init(pitch: Int, channel: Int = 0, velocity: Int = 75, start: Double, duration: Double, releaseVelocity: Int = 0, attackOrder: Int = Int.max - 1, releaseOrder: Int = Int.max) {
            self.pitch = pitch; self.channel = channel; self.velocity = velocity
            self.start = start; self.duration = duration; self.releaseVelocity = releaseVelocity
            self.attackOrder = attackOrder; self.releaseOrder = releaseOrder
        }
        var name: String {
            let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
            return names[min(127, max(0, pitch)) % 12] + String(pitch / 12 - 1)
        }
    }
    var notes: [Note] = []
    private var other: [(Int, MIDIRecording.Event)] = []
    private(set) var endTime: Double = 0
    var bpm: Double = 120
    var meter: MIDIRecording.Meter = .fourFour
    var secondsPerBeat: Double { 60 / bpm }
    var secondsPerMeasure: Double { meter.quarterBeats * secondsPerBeat }
    var measureCount: Int {
        let last = notes.map { max($0.start + $0.duration, $0.start + 0.000001) }.max() ?? 0
        return max(1, Int(ceil(last / secondsPerMeasure - 0.000000001)))
    }
    func measureIndex(at seconds: Double) -> Int { max(0, Int(floor(seconds / secondsPerMeasure + 0.000000001))) }
    func notes(inMeasure index: Int) -> [Note] {
        let start = Double(index) * secondsPerMeasure
        let end = start + secondsPerMeasure
        return notes.filter { $0.start < end - 0.000000001 && ($0.start >= start - 0.000000001 || $0.start + $0.duration > start + 0.000000001) }
    }
    struct CleanupResult {
        let changed: Int
        let skipped: Int
    }
    // Snap only existing attacks and lengths to the chosen grid. Preserve pitches,
    // velocity, all original non-note events and the original file. Never merge
    // repeated notes or move an attack out of its original bar.
    mutating func clean(grid: Double, measure: Int? = nil) throws -> CleanupResult {
        guard grid.isFinite, grid > 0, grid <= meter.quarterBeats else { throw EditError.invalidNote }
        let unit = grid * secondsPerBeat
        let epsilon = 0.000000001
        var proposed = self
        var changed = 0, skipped = 0
        for i in notes.indices.sorted(by: { notes[$0].start < notes[$1].start }) {
            let original = notes[i]
            let bar = measureIndex(at: original.start)
            if let measure, bar != measure { continue }
            let barStart = Double(bar) * secondsPerMeasure
            let lastSlot = max(0, floor((secondsPerMeasure - epsilon) / unit))
            let slot = min(lastSlot, max(0, ((original.start - barStart) / unit).rounded()))
            let start = barStart + slot * unit
            let duration = max(unit, (original.duration / unit).rounded() * unit)
            let end = start + duration
            let overlaps = proposed.notes.indices.contains { j in
                guard j != i else { return false }
                let other = proposed.notes[j]
                return other.pitch == original.pitch && other.channel == original.channel &&
                    start < other.start + other.duration - epsilon && end > other.start + epsilon
            }
            if overlaps { skipped += 1; continue }
            if abs(start - original.start) > epsilon || abs(duration - original.duration) > epsilon {
                proposed.notes[i].start = start
                proposed.notes[i].duration = duration
                changed += 1
            }
        }
        _ = try proposed.encode() // Validate rounded MIDI ticks before updating the editable draft.
        self = proposed
        return CleanupResult(changed: changed, skipped: skipped)
    }
    var controllerEvents: [MIDIRecording.Event] { other.map { $0.1 } }
    var sustainCount: Int { other.filter { $0.1.status & 0xF0 == 0xB0 && $0.1.data1 == 64 }.count }

    init(data: Data) throws {
        let bytes = Array(data)
        let header: [UInt8] = [0x4D,0x54,0x68,0x64,0,0,0,6,0,0,0,1,1,0xF4,0x4D,0x54,0x72,0x6B]
        guard bytes.count >= 33, bytes.count <= 8_000_000, Array(bytes.prefix(18)) == header else { throw EditError.unsupported }
        let length = bytes[18..<22].reduce(0) { ($0 << 8) | Int($1) }
        guard length == bytes.count - 22 else { throw EditError.unsupported }
        var index = 22
        func byte() throws -> UInt8 {
            guard index < bytes.count else { throw EditError.unsupported }
            defer { index += 1 }
            return bytes[index]
        }
        func vlq() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let b = try byte()
                value = (value << 7) | Int(b & 0x7F)
                if b & 0x80 == 0 { return value }
            }
            throw EditError.unsupported
        }
        guard try vlq() == 0, try byte() == 0xFF, try byte() == 0x51, try vlq() == 3 else { throw EditError.unsupported }
        let high = try byte(), mid = try byte(), low = try byte()
        let tempo = Int(high) << 16 | Int(mid) << 8 | Int(low)
        guard (200_000...2_000_000).contains(tempo) else { throw EditError.unsupported }
        bpm = 60_000_000 / Double(tempo)
        let secondsPerTick = Double(tempo) / 500_000_000
        // New edited copies may carry a single meter event immediately after tempo.
        // Old PianoMentor recordings have no meter event and default to 4/4.
        if index + 8 <= bytes.count, Array(bytes[index..<(index + 4)]) == [0, 0xFF, 0x58, 4] {
            index += 4
            let numerator = Int(try byte()), denominatorPower = Int(try byte())
            _ = try byte(); _ = try byte()
            guard let found = MIDIRecording.Meter.allCases.first(where: { $0.numerator == numerator && $0.denominatorPower == denominatorPower }) else { throw EditError.unsupported }
            meter = found
        }
        var tick = 0
        var order = 0
        var held: [Int: Note] = [:]
        var ended = false
        while index < bytes.count {
            tick += try vlq()
            guard tick <= 0x0FFFFFFF else { throw EditError.unsupported }
            let time = Double(tick) * secondsPerTick
            let status = try byte()
            if status == 0xFF {
                guard try byte() == 0x2F, try vlq() == 0, index == bytes.count, held.isEmpty else { throw EditError.unsupported }
                endTime = time
                ended = true
                break
            }
            let kind = status & 0xF0
            guard (0x80...0xE0).contains(kind) else { throw EditError.unsupported }
            let a = try byte()
            let b: UInt8
            if kind == 0xC0 || kind == 0xD0 { b = 0 } else { b = try byte() }
            guard a < 128, b < 128 else { throw EditError.unsupported }
            let channel = Int(status & 0x0F)
            let key = channel * 128 + Int(a)
            if kind == 0x90 && b > 0 {
                guard held[key] == nil else { throw EditError.unsupported }
                held[key] = Note(pitch: Int(a), channel: channel, velocity: Int(b), start: time, duration: 0, attackOrder: order)
            } else if kind == 0x80 || kind == 0x90 {
                if var n = held.removeValue(forKey: key) {
                    n.duration = time - n.start
                    n.releaseVelocity = Int(b)
                    n.releaseOrder = order
                    notes.append(n)
                } else {
                    other.append((order, .init(seconds: time, status: status, data1: a, data2: b)))
                }
            } else {
                if kind == 0xB0 && (a == 120 || a == 123) && held.values.contains(where: { $0.channel == channel }) {
                    throw EditError.unsupported
                }
                other.append((order, .init(seconds: time, status: status, data1: a, data2: b)))
            }
            order += 1
        }
        guard ended else { throw EditError.unsupported }
        notes.sort { $0.attackOrder < $1.attackOrder }
    }
    func encode() throws -> Data {
        guard bpm.isFinite, (30...300).contains(bpm) else { throw EditError.invalidNote }
        let tick = Double((60_000_000 / bpm).rounded()) / 500_000_000
        var lastEnd: [Int: (Double, Int)] = [:]
        var ordered = other
        // Stable ordering also covers multiple newly inserted notes with no original event order.
        let sortedNotes = notes.enumerated().sorted { a, b in
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            if a.element.attackOrder != b.element.attackOrder { return a.element.attackOrder < b.element.attackOrder }
            return a.offset < b.offset
        }
        for item in sortedNotes {
            let n = item.element
            guard (0...127).contains(n.pitch), (0...15).contains(n.channel),
                  (1...127).contains(n.velocity), (0...127).contains(n.releaseVelocity),
                  n.start.isFinite, n.start >= 0, n.duration.isFinite, n.duration >= 0,
                  (n.start + n.duration) / tick <= Double(0x0FFFFFFF) else { throw EditError.invalidNote }
            let key = n.channel * 128 + n.pitch
            let startTick = (n.start / tick).rounded()
            let endTick = ((n.start + n.duration) / tick).rounded()
            var attackOrder = n.attackOrder
            if let previous = lastEnd[key] {
                guard startTick >= previous.0 else { throw EditError.overlap }
                // A release and a following attack may legitimately share a tick.
                // Keep the release first (the stable append order breaks equal-order ties).
                if startTick == previous.0 { attackOrder = max(attackOrder, previous.1) }
            }
            let releaseOrder = endTick == startTick ? max(n.releaseOrder, attackOrder) : n.releaseOrder
            lastEnd[key] = (endTick, releaseOrder)
            let pitch = UInt8(n.pitch), channel = UInt8(n.channel)
            ordered.append((attackOrder, .init(seconds: n.start, status: 0x90 | channel, data1: pitch, data2: UInt8(n.velocity))))
            ordered.append((releaseOrder, .init(seconds: n.start + n.duration, status: 0x80 | channel, data1: pitch, data2: UInt8(n.releaseVelocity))))
        }
        let events = ordered.enumerated().sorted {
            let a = ($0.element.1.seconds / tick).rounded(), b = ($1.element.1.seconds / tick).rounded()
            if a != b { return a < b }
            if $0.element.0 != $1.element.0 { return $0.element.0 < $1.element.0 }
            return $0.offset < $1.offset
        }.map { $0.element.1 }
        // Normalize to the actual output tick to keep equal-tick event order stable.
        let normalized = events.map {
            MIDIRecording.Event(seconds: ($0.seconds / tick).rounded() * tick, status: $0.status, data1: $0.data1, data2: $0.data2)
        }
        return MIDIRecording.encode(normalized, endTime: endTime, tempoBPM: bpm, meter: meter)
    }
}

// Local persistence for the recording studio. Old captures remain in their
// existing locations for backward compatibility; new named pieces are separate.
struct RecordingStore {
    let root: URL
    init(root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) { self.root = root }
    var regularLibrary: URL { root.appendingPathComponent("MIDI Library", isDirectory: true) }
    var savedFolder: URL { root.appendingPathComponent("My Recordings", isDirectory: true) }
    var draftFolder: URL { root.appendingPathComponent("Recording Drafts", isDirectory: true) }
    var originalDraft: URL { draftFolder.appendingPathComponent("Current performance.mid") }
    var workingDraft: URL { draftFolder.appendingPathComponent("Working copy.mid") }
    var hasDraft: Bool {
        FileManager.default.fileExists(atPath: originalDraft.path) ||
        FileManager.default.fileExists(atPath: workingDraft.path)
    }
    var currentDraft: URL { FileManager.default.fileExists(atPath: workingDraft.path) ? workingDraft : originalDraft }

    // Foundation can return different URL representations for the same file,
    // particularly relative directory entries and /var versus /private/var on Apple OSes.
    // Resolve only the directory (never a recording symlink) for classification.
    private func folderPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
    func isDraft(_ url: URL) -> Bool {
        guard url.isFileURL, folderPath(url.deletingLastPathComponent()) == folderPath(draftFolder) else { return false }
        return url.lastPathComponent == originalDraft.lastPathComponent || url.lastPathComponent == workingDraft.lastPathComponent
    }
    func isSavedRecording(_ url: URL) -> Bool {
        guard url.isFileURL, ["mid", "midi"].contains(url.pathExtension.lowercased()) else { return false }
        let parent = folderPath(url.deletingLastPathComponent())
        guard parent == folderPath(savedFolder) ||
            (parent == folderPath(regularLibrary) && url.lastPathComponent.hasPrefix("MIDI recording ")) else { return false }
        // Use the entry's own type, not the type of a symlink target.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return (attributes[.type] as? FileAttributeType) == .typeRegular
    }
    func savedRecordings() -> [URL] {
        let fm = FileManager.default
        return [savedFolder, regularLibrary].flatMap { folder in
            // Enumerate names and construct absolute URLs from the known folder so
            // callers get the same URL representation as capture/save and playlists.
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { name -> URL? in
                let entry = folder.appendingPathComponent(name, isDirectory: false)
                return isSavedRecording(entry) ? entry : nil
            }
        }
    }
    func title(for url: URL) -> String {
        if isDraft(url) { return "Unsaved recording" }
        let base = url.deletingPathExtension().lastPathComponent
        if folderPath(url.deletingLastPathComponent()) == folderPath(savedFolder),
           let suffix = base.range(of: " - rec-", options: .backwards),
           base[suffix.upperBound...].count == 8 {
            return String(base[..<suffix.lowerBound])
        }
        return base
    }
    private func writeNewFile(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".recording-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        // Moving within the same directory publishes the complete file without overwriting.
        try fm.moveItem(at: temporary, to: url)
    }
    func capture(_ data: Data) throws -> URL {
        let fm = FileManager.default
        guard !hasDraft else { throw MIDIRecordingEdit.EditError.unsupported }
        try fm.createDirectory(at: draftFolder, withIntermediateDirectories: true)
        // Do not replace an earlier recoverable performance.
        try writeNewFile(data, to: originalDraft)
        return originalDraft
    }
    func updateDraft(_ data: Data) throws {
        guard hasDraft else { throw MIDIRecordingEdit.EditError.unsupported }
        try data.write(to: workingDraft, options: .atomic)
    }
    func discardDraft() throws {
        let fm = FileManager.default
        // Remove the edited draft first; the original is recoverable if this fails.
        for url in [workingDraft, originalDraft] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }
    func save(_ data: Data, title: String) throws -> URL {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r\t").union(.controlCharacters)).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = String(safe.prefix(90)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != ".", clean != ".." else { throw MIDIRecordingEdit.EditError.invalidNote }
        let fm = FileManager.default
        try fm.createDirectory(at: savedFolder, withIntermediateDirectories: true)
        let name = clean + " - rec-" + String(UUID().uuidString.prefix(8))
        let url = savedFolder.appendingPathComponent(name).appendingPathExtension("mid")
        try writeNewFile(data, to: url)
        return url
    }
}
