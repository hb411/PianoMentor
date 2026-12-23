import Foundation

@main struct ENSPIRECatalogTests {
    static func main() throws {
        let piano = try ENSPIRECatalog(address: " 192.168.1.25 ")
        precondition(piano.address == "192.168.1.25")
        let localized = try ENSPIRECatalog(address: " 10,0,0,60 ")
        precondition(localized.address == "10.0.0.60")
        for value in ["8.8.8.8", "192.168.1.256", "http://192.168.1.25", "192.168.1.25:80",
                      "192.168.001.25", "172.32.0.1", "127.0.0.1", "192.168.1.25/a", "10.0.0.1@8.8.8.8", "8,8,8,8", "10,,0,60", "10,0,0,999"] {
            do { _ = try ENSPIRECatalog(address: value); fatalError("Address accepted: " + value) }
            catch ENSPIRECatalog.Failure.invalidAddress { }
        }
        let device = try ENSPIRECatalog.decodeDevice(Data(#"{"disklavier_id":"DKV123456789012","api_version":"1.0","enspire_model":"ST","enspire_version":"5.24.00"}"#.utf8))
        precondition(device.model == "ST")
        let fixture = Data(#"{"status":"ok","error_info":"","song_list":[{"song_id":1,"song_title":"Prelude"},{"song_id":"2","song_title":"Sonata"},{"song_id":1,"song_title":"Duplicate"},{"song_id":-1,"song_title":"Invalid"}]}"#.utf8) + Data([10,0])
        let songs = try ENSPIRECatalog.decodeCatalogue(fixture)
        precondition(songs == [.init(id: 1, title: "Prelude"), .init(id: 2, title: "Sonata")])
        do { _ = try ENSPIRECatalog.decodeCatalogue(Data(#"{"status":"error","error_info":"no song","song_list":[]}"#.utf8)); fatalError("Error accepted") }
        catch ENSPIRECatalog.Failure.noSongs { }
        do { _ = try ENSPIRECatalog.decodeDevice(Data(#"{"api_version":"1.0","disklavier_id":"other"}"#.utf8)); fatalError("Unidentified device accepted") }
        catch ENSPIRECatalog.Failure.unidentifiedDevice { }
        let playback = try ENSPIRECatalog.decodePlayback(Data(#"{"playback_status":"play","song_title":"Prelude","song_artist":"Bach","playback_position":"32000","song_length":"65000","volume_main":"45"}"#.utf8))
        precondition(playback.positionSeconds == 32 && playback.lengthSeconds == 65 && playback.title == "Prelude")
        precondition(playback.mainVolume == 45)
        let noVolume = try ENSPIRECatalog.decodePlayback(Data(#"{"playback_status":"pause","volume_main":"101"}"#.utf8))
        precondition(noVolume.mainVolume == nil)
        let missingVolume = try ENSPIRECatalog.decodePlayback(Data(#"{"playback_status":"pause"}"#.utf8))
        precondition(missingVolume.mainVolume == nil)
        let resumeURL = try piano.endpoint(.resume)
        let volumeURL = try piano.endpoint(.volume, volume: 35)
        let stopURL = try piano.endpoint(.stop)
        precondition(resumeURL.absoluteString == "http://192.168.1.25/api/1.0/play")
        precondition(stopURL.absoluteString == "http://192.168.1.25/api/1.0/stop")
        precondition(volumeURL.absoluteString == "http://192.168.1.25/api/1.0/set_volume_main?_v=35")
        do { _ = try piano.endpoint(.volume, volume: 101); fatalError("Invalid volume accepted") }
        catch ENSPIRECatalog.Failure.invalidVolume { }
        try ENSPIRECatalog.verifyTransport(Data([10,0]))
        try ENSPIRECatalog.verifyTransport(Data(#"{"status":"ok"}"#.utf8))
        do { try ENSPIRECatalog.verifyTransport(Data(#"{"status":"error"}"#.utf8)); fatalError("Transport error accepted") }
        catch ENSPIRECatalog.Failure.refused { }
        let before = ENSPIREInputEvidence(packets: 100, sensing: 98, attacks: 3, releases: 3, sustain: 2)
        let after = before + .init(packets: 40, sensing: 34, attacks: 0, releases: 0, sustain: 6)
        precondition(after.since(before) == .init(packets: 40, sensing: 34, attacks: 0, releases: 0, sustain: 6))
        precondition(before.since(after) == nil)
        precondition((before + .init(attacks: 3, releases: 3)).since(before)?.attacks == 3)
        let local = ENSPIRECatalog.ipv4Number("10.0.0.20")!
        let addresses = ENSPIRECatalog.discoveryAddresses(local: local, mask: 0xFFFFFF00, preferred: "10.0.0.4")
        precondition(addresses.count == 253 && addresses.first == "10.0.0.4")
        precondition(addresses.contains("10.0.0.6") && !addresses.contains("10.0.0.20") && !addresses.contains("10.0.0.255"))
        let small = ENSPIRECatalog.discoveryAddresses(local: ENSPIRECatalog.ipv4Number("192.168.3.160")!, mask: 0xFFFFFF80, preferred: nil)
        precondition(small.count == 125 && small.first == "192.168.3.129" && small.last == "192.168.3.254")
        precondition(ENSPIRECatalog.discoveryAddresses(local: ENSPIRECatalog.ipv4Number("8.8.8.8")!, mask: 0xFFFFFF00, preferred: nil).isEmpty)
        let routing = try ENSPIRECatalog.decodeMIDIRouting(Data(#"{"system":{"password":"secret"},"midi":{"midi_out_port":"usb","midi_out_type":"keyboard","kbd_out_ch":1}}"#.utf8))
        precondition(routing == "Port: usb · Mode: keyboard · Channel: 1")
        let settingsURL = try piano.endpoint(.midiSettings)
        precondition(settingsURL.absoluteString == "http://192.168.1.25/ctrl/settings.json")
        var visuals = ENSPIREVisualHistory()
        let first = ENSPIREVisualAttack(source: 1, channel: 1, pitch: 60, onset: 9.99, receivedAt: 10)
        let repeatAttack = ENSPIREVisualAttack(source: 1, channel: 1, pitch: 60, onset: 10.02, receivedAt: 10.02)
        let other = ENSPIREVisualAttack(source: 2, channel: 2, pitch: 72, onset: 10.02, receivedAt: 10.02)
        let outside = ENSPIREVisualAttack(source: 1, channel: 1, pitch: 12, onset: 10, receivedAt: 10)
        visuals.record([first, repeatAttack, other, outside])
        let selected = visuals.attacks(sources: [1], since: 9)
        precondition(selected == [first, repeatAttack])
        // A short note may be released in the same packet: even with no held
        // pitches the display must flash its actual attack.
        precondition(ENSPIREVisualHistory.visiblePitches(held: [], attacks: selected, now: 10.1) == [60])
        precondition(ENSPIREVisualHistory.visiblePitches(held: [64], attacks: selected, now: 11) == [64])
        // Recently released notes clear after a short phrase; long-held notes
        // remain, without duplicated old strikes of the same key.
        precondition(ENSPIREVisualHistory.staffAttacks(held: [], attacks: selected, now: 11) == selected)
        precondition(ENSPIREVisualHistory.staffAttacks(held: [], attacks: selected, now: 12).isEmpty)
        precondition(ENSPIREVisualHistory.staffAttacks(held: [60], attacks: selected, now: 12) == [repeatAttack])
        precondition(ENSPIREVisualHistory.staffAttacks(held: [], attacks: selected, now: 9).isEmpty)
        precondition(visuals.attacks(sources: [2], since: 9) == [other])
        precondition(visuals.attacks(sources: [1], since: 10.01) == [repeatAttack])
        visuals.record(Array(repeating: first, count: 200))
        precondition(visuals.attacks(sources: [1], since: 9).count == 128)
        visuals.retainSources([2])
        precondition(visuals.attacks(sources: [1], since: 9).isEmpty)
        print("ENSPIRE catalogue, discovery, routing, input evidence and visual event fixtures passed")
    }
}
