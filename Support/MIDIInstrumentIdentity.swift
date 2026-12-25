import Foundation

// CoreMIDI drivers may provide only a generic family name. Never infer a
// specific product from a manufacturer or generic USB descriptor.
enum MIDIInstrumentIdentity {
    static func isGeneric(_ value: String) -> Bool {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stripped = name.hasPrefix("yamaha corporation ") ? String(name.dropFirst("yamaha corporation ".count))
            : name.hasPrefix("yamaha ") ? String(name.dropFirst("yamaha ".count)) : name
        return ["", "digital keyboard", "digital piano", "midi keyboard", "midi device", "midi interface", "usb midi", "usb-midi", "keyboard", "midi", "yamaha", "yamaha corporation"].contains(stripped)
    }
    static func preferredModel(_ reported: [String?]) -> String? {
        let candidates = reported.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return candidates.first(where: { !isGeneric($0) }) ?? candidates.first
    }
}
