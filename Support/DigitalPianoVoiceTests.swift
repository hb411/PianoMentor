import Foundation

@main struct DigitalPianoVoiceTests {
    static func main() {
        let twoHands = DigitalPianoVoice.setup(channels: [0, 1])
        precondition(twoHands.map(\.wireBytes) == [
            [0xB0, 0, 0], [0xB0, 32, 0], [0xC0, 0],
            [0xB1, 0, 0], [0xB1, 32, 0], [0xC1, 0]
        ])
        precondition(DigitalPianoVoice.setup(channels: [9, 16, 255]).isEmpty)
        precondition(DigitalPianoVoice.setup(channels: []).isEmpty)
        precondition(DigitalPianoVoice.setup(channels: [15, 2, 9]).map(\.status) == [0xB2, 0xB2, 0xC2, 0xBF, 0xBF, 0xCF])
        precondition(DigitalPianoVoice.wireBytes(status: 0x90, data1: 60, data2: 85) == [0x90, 60, 85])
        precondition(DigitalPianoVoice.wireBytes(status: 0x80, data1: 60, data2: 0) == [0x80, 60, 0])
        precondition(DigitalPianoVoice.wireBytes(status: 0xB0, data1: 64, data2: 127) == [0xB0, 64, 127])
        precondition(DigitalPianoVoice.wireBytes(status: 0xD1, data1: 80, data2: 0) == [0xD1, 80])
        var tracker = DigitalPianoVoice.Tracker()
        tracker.receive(status: 0xB0, data1: 0, data2: 0)
        tracker.receive(status: 0xB0, data1: 32, data2: 0)
        precondition(tracker.selected == nil)
        tracker.receive(status: 0xC0, data1: 16, data2: 0)
        precondition(tracker.selected == DigitalPianoVoice.Voice(program: 16))
        precondition(DigitalPianoVoice.Mode.followKeyboard.voice(followed: tracker.selected)?.label == "Drawbar organ")
        precondition(DigitalPianoVoice.setup(channels: [0, 1], voice: tracker.selected!).map(\.wireBytes) == [
            [0xB0, 0, 0], [0xB0, 32, 0], [0xC0, 16],
            [0xB1, 0, 0], [0xB1, 32, 0], [0xC1, 16]
        ])
        precondition(DigitalPianoVoice.Mode.followKeyboard.voice(followed: nil) == DigitalPianoVoice.Voice())
        precondition(DigitalPianoVoice.Mode.receiver.voice(followed: tracker.selected) == nil)
        tracker.receive(status: 0xB2, data1: 32, data2: 8)
        tracker.receive(status: 0xC2, data1: 5, data2: 0)
        precondition(tracker.selected == DigitalPianoVoice.Voice(msb: 0, lsb: 8, program: 5))
        precondition(MIDIInstrumentIdentity.isGeneric("Yamaha Corporation Digital Keyboard"))
        precondition(!MIDIInstrumentIdentity.isGeneric("Yamaha PSS-A50"))
        precondition(MIDIInstrumentIdentity.preferredModel(["Digital Keyboard", "PSS-A50", nil]) == "PSS-A50")
        precondition(MIDIInstrumentIdentity.preferredModel(["Yamaha Corporation Disklavier", "Digital Keyboard"]) == "Yamaha Corporation Disklavier")
        precondition(MIDIInstrumentIdentity.preferredModel(["Digital Keyboard", nil]) == "Digital Keyboard")
        print("Digital piano voice setup, packet lengths and instrument identification passed")
    }
}
