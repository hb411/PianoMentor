import Foundation

// Standard MIDI format 0, 500 PPQN and 120 BPM => one tick per millisecond.
// This records the incoming performance, not a Yamaha proprietary song catalogue.
struct MIDIRecording {
    struct Event {
        let seconds: Double
        let status: UInt8
        let data1: UInt8
        let data2: UInt8
    }
    static func encode(_ events: [Event], endTime: Double? = nil) -> Data {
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
        var track: [UInt8] = [0, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20]
        var previous: UInt32 = 0
        var held: Set<UInt16> = []
        var pedalChannels: Set<UInt8> = []
        for item in sorted {
            let event = item.element
            let kind = event.status & 0xF0
            guard (kind >= 0x80 && kind <= 0xE0), event.data1 < 128, event.data2 < 128 else { continue }
            let ms = UInt32(min(Double(0x0FFFFFFF), (event.seconds * 1000).rounded()))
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
        let stopTick = endTime.flatMap { $0.isFinite && $0 >= 0 ? UInt32(min(Double(0x0FFFFFFF), ($0 * 1000).rounded())) : nil } ?? previous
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
