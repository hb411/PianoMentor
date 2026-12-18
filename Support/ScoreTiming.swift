import Foundation

// MIDI's time signatures are stored as meta events, not in the note durations.
// Quarter-note beats are used by AudioToolbox, so 6/8 is three quarter beats.
struct ScoreTiming {
    struct Meter: Equatable {
        let beat: Double
        let numerator: Int
        let denominator: Int
        var length: Double { Double(numerator) * 4 / Double(denominator) }
    }
    static func meters(in data: Data) -> [Meter] {
        let bytes = Array(data)
        func be(_ offset: Int, _ count: Int) -> Int? {
            guard offset >= 0, count >= 0, offset + count <= bytes.count else { return nil }
            var value = 0
            for i in offset..<(offset + count) { value = (value << 8) | Int(bytes[i]) }
            return value
        }
        let fallback = [Meter(beat: 0, numerator: 4, denominator: 4)]
        guard bytes.count >= 14, Array(bytes[0..<4]) == [77,84,104,100],
              let header = be(4,4), header >= 6, header <= bytes.count - 8,
              let division = be(12,2), division > 0, division < 0x8000 else { return fallback }
        var result: [Double: Meter] = [0: fallback[0]]
        var offset = 8 + header
        while offset + 8 <= bytes.count {
            guard let length = be(offset+4,4), length <= bytes.count - offset - 8 else { break }
            let isTrack = Array(bytes[offset..<(offset+4)]) == [77,84,114,107]
            let end = offset + 8 + length
            var i = offset + 8
            offset = end
            guard isTrack else { continue }
            var tick = 0
            var running: UInt8 = 0
            func readVLQ() -> Int? {
                var value = 0
                for _ in 0..<4 {
                    guard i < end else { return nil }
                    let b = bytes[i]; i += 1
                    value = (value << 7) | Int(b & 0x7F)
                    if b < 0x80 { return value }
                }
                return nil
            }
            while i < end {
                guard let delta = readVLQ(), i < end else { break }
                tick += delta
                var status = bytes[i]
                if status >= 0x80 { i += 1; running = status < 0xF0 ? status : 0 }
                else { status = running; if status == 0 { break } }
                if status == 0xFF {
                    guard i < end else { break }; let kind = bytes[i]; i += 1
                    guard let n = readVLQ(), n <= end - i else { break }
                    if kind == 0x58, n >= 2, bytes[i] > 0, bytes[i+1] <= 6 {
                        let beat = Double(tick) / Double(division)
                        result[beat] = Meter(beat: beat, numerator: Int(bytes[i]), denominator: 1 << Int(bytes[i+1]))
                    }
                    i += n
                } else if status == 0xF0 || status == 0xF7 {
                    guard let n = readVLQ(), n <= end - i else { break }; i += n
                } else if status < 0xF0 {
                    let kind = status & 0xF0
                    let n = kind == 0xC0 || kind == 0xD0 ? 1 : 2
                    guard n <= end - i else { break }; i += n
                } else { break }
            }
        }
        return result.values.sorted { $0.beat < $1.beat }
    }
    static func measureStarts(meters: [Meter], through lastBeat: Double) -> [Double] {
        guard lastBeat.isFinite, lastBeat >= 0 else { return [0] }
        let ordered = meters.isEmpty ? [Meter(beat: 0, numerator: 4, denominator: 4)] : meters
        var result: [Double] = []
        for (index, meter) in ordered.enumerated() {
            let end = index+1 < ordered.count ? min(lastBeat+0.000001, ordered[index+1].beat) : lastBeat+0.000001
            var beat = meter.beat
            while beat < end && result.count < 100_000 {
                result.append(beat); beat += meter.length
            }
        }
        return result
    }
    // Reading guides split common-time measures into two half-bar patterns.
    // They never change the actual metrical grid, pedal schedule or playback.
    static func halfMeasureGuides(measures: [Double], meters: [Meter], through lastBeat: Double) -> [Double] {
        let ordered = meters.sorted { $0.beat < $1.beat }
        var result: [Double] = []
        var meterIndex = 0
        for (index, start) in measures.enumerated() {
            while meterIndex+1 < ordered.count && ordered[meterIndex+1].beat <= start + 0.000001 { meterIndex += 1 }
            let meter = ordered.isEmpty ? Meter(beat: 0, numerator: 4, denominator: 4) : ordered[meterIndex]
            guard meter.numerator == 4 && meter.denominator == 4 else { continue }
            let end = index+1 < measures.count ? measures[index+1] : lastBeat
            if end > start + 2.000001 { result.append(start+2) }
        }
        return result
    }
    // Assisted pedal: a new pedal stroke after each bar starts, lifted shortly
    // before the next bar. No synthetic changes when original CC64 exists.
    static func assistedPedal(boundaries: [Double], end: Double, speed: Double) -> [MechanicalPlanner.Pedal] {
        var events: [MechanicalPlanner.Pedal] = []
        let finite = boundaries.filter { $0.isFinite && $0 >= 0 && $0 < end }.sorted()
        for (index, start) in finite.enumerated() {
            let next = index+1 < finite.count ? finite[index+1] : end
            let interval = next - start
            guard interval > 0.02 else { continue }
            let gap = min(0.10 * speed, interval * 0.15)
            events.append(.init(time: start + gap, value: 127, channel: 0))
            events.append(.init(time: next - gap, value: 0, channel: 0))
        }
        return events
    }
    // Consume a real-time scheduling interval at the live speed. Clamp to avoid
    // spilling a delayed callback into the following physical MIDI event group.
    static func rate(tempo: Double, reference: Double) -> Double {
        min(2, max(0.25, tempo)) / min(2, max(0.25, reference))
    }
    static func consume(remaining: Double, elapsed: Double, rate: Double) -> Double {
        max(0, remaining - max(0, elapsed) * rate)
    }
    // Per-event minimum real-time gates from the hardware-proven initial plan.
    // When the user speeds up mid-song, allow the tempo to flex rather than
    // shorten a physical key below its planned hold/recovery limit.
    static func physicalLimits(events: [MechanicalPlanner.Event], hold: Double, gap: Double) -> [Int: Double] {
        var attacks: [UInt8: Double] = [:], releases: [UInt8: Double] = [:]
        var limits: [Int: Double] = [:]
        for (index, event) in events.enumerated() {
            if event.3 == 0x90 {
                if let release = releases[event.1] { limits[index] = max(0, min(gap, event.0-release)) }
                attacks[event.1] = event.0
            } else if event.3 == 0x80 {
                if let attack = attacks[event.1] { limits[index] = max(0, min(hold, event.0-attack)) }
                releases[event.1] = event.0
            }
        }
        return limits
    }

}
