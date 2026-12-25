import Foundation

// Standard MIDI timing remains untouched. Apply a single selected voice to the
// melodic receive channels used by the current performance, not the panel.
enum DigitalPianoVoice {
    struct Voice: Equatable {
        var msb: UInt8 = 0
        var lsb: UInt8 = 0
        var program: UInt8 = 0
        var label: String {
            if msb == 0 && lsb == 0 {
                switch program {
                case 0: return "Grand piano"
                case 4: return "Electric piano 1"
                case 5: return "Electric piano 2"
                case 2: return "Electric grand"
                case 16: return "Drawbar organ"
                case 18: return "Rock organ"
                default: break
                }
            }
            return "MIDI voice \(Int(program) + 1)"
        }
    }

    enum Mode: String, Codable, CaseIterable {
        case followKeyboard, grandPiano, electricPiano, organ, receiver
        var title: String {
            switch self {
            case .followKeyboard: return "Follow keyboard"
            case .grandPiano: return "Grand piano"
            case .electricPiano: return "Electric piano"
            case .organ: return "Organ"
            case .receiver: return "Receiver's current voices"
            }
        }
        func voice(followed: Voice?) -> Voice? {
            switch self {
            case .followKeyboard: return followed ?? Voice()
            case .grandPiano: return Voice()
            case .electricPiano: return Voice(program: 4)
            case .organ: return Voice(program: 16)
            case .receiver: return nil
            }
        }
    }

    // Bank selects may arrive in separate callbacks before the Program Change.
    // Track per source channel, and publish only the complete chosen voice.
    struct Tracker {
        private var banks: [UInt8: Voice] = [:]
        private(set) var selected: Voice?
        mutating func receive(status: UInt8, data1: UInt8, data2: UInt8) {
            let channel = status & 0x0F
            var voice = banks[channel] ?? Voice()
            switch status & 0xF0 {
            case 0xB0 where data1 == 0:
                voice.msb = data2 & 0x7F
            case 0xB0 where data1 == 32:
                voice.lsb = data2 & 0x7F
            case 0xC0:
                voice.program = data1 & 0x7F
                selected = voice
            default:
                return
            }
            banks[channel] = voice
        }
    }

    struct Message: Equatable {
        let status: UInt8
        let data1: UInt8
        let data2: UInt8
        var wireBytes: [UInt8] {
            DigitalPianoVoice.wireBytes(status: status, data1: data1, data2: data2)
        }
    }

    static func wireBytes(status: UInt8, data1: UInt8, data2: UInt8) -> [UInt8] {
        let command = status & 0xF0
        return command == 0xC0 || command == 0xD0 ? [status, data1] : [status, data1, data2]
    }

    static func setup(channels: Set<UInt8>, voice: Voice = Voice()) -> [Message] {
        channels.sorted().filter { $0 < 16 && $0 != 9 }.flatMap { channel in
            [Message(status: 0xB0 | channel, data1: 0, data2: voice.msb),
             Message(status: 0xB0 | channel, data1: 32, data2: voice.lsb),
             Message(status: 0xC0 | channel, data1: voice.program, data2: 0)]
        }
    }
}
