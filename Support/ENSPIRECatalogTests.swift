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
        print("ENSPIRE catalogue and input evidence fixtures passed")
    }
}
