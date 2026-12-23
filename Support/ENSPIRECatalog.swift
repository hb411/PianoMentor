import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The ENSPIRE's versioned local API exposes catalogue metadata and transport,
// not the music file or note stream. Never infer notes from a song title.
struct ENSPIRECatalog: Sendable {
    enum Failure: LocalizedError {
        case invalidAddress, invalidResponse, unidentifiedDevice, refused, noSongs, invalidVolume
        case unexpectedHTTPStatus(Int)
        case discoveryUnavailable, pianoNotFound, multiplePianos
        var errorDescription: String? {
            switch self {
            case .invalidAddress: return "Enter the piano's private IPv4 address, for example 192.168.1.25."
            case .invalidResponse: return "Unexpected reply. Check the ENSPIRE firmware and local network access."
            case .unexpectedHTTPStatus(let code): return "Piano returned HTTP \(code)."
            case .unidentifiedDevice: return "The address did not identify itself as an ENSPIRE."
            case .refused: return "The piano declined the request. Check the controller and connection."
            case .noSongs: return "The piano reported no built-in songs."
            case .invalidVolume: return "Piano volume must be between 0 and 100."
            case .discoveryUnavailable: return "Connect this iPad to the piano’s Wi-Fi network or enter its address manually."
            case .pianoNotFound: return "No matching Disklavier was found. Check Local Network permission, Wi-Fi and piano power, or enter its address manually."
            case .multiplePianos: return "More than one Disklavier was found. Enter the address of the piano you want to use."
            }
        }
    }

    struct Song: Identifiable, Equatable, Sendable {
        let id: Int
        let title: String
        let artist: String
        let category: String?
        init(id: Int, title: String, artist: String = "", category: String? = nil) {
            self.id = id; self.title = title; self.artist = artist; self.category = category
        }
        func inCategory(_ category: String?) -> Song {
            Song(id: id, title: title, artist: artist, category: category)
        }
    }

    struct Album: Identifiable, Equatable, Sendable {
        let id: Int
        let title: String
    }
    struct SongSection: Identifiable, Equatable {
        let title: String
        let songs: [Song]
        var id: String { title }
    }

    // Sort only the browse presentation; never renumber the device's song IDs.
    static func sortedSongs(_ songs: [Song], search: String = "") -> [Song] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ text: String) -> Bool {
            text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return songs.filter { song in
            query.isEmpty || matches(song.title) || matches(song.artist) || matches(song.category ?? "")
        }.sorted { a, b in
            let order = a.title.localizedStandardCompare(b.title)
            if order != .orderedSame { return order == .orderedAscending }
            return a.id < b.id
        }
    }
    static func songSections(_ songs: [Song], search: String = "") -> [SongSection] {
        let groups = Dictionary(grouping: sortedSongs(songs, search: search)) { $0.category ?? "Uncategorized" }
        return groups.keys.sorted { a, b in
            if a == "Uncategorized" { return false }
            if b == "Uncategorized" { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }.map { SongSection(title: $0, songs: groups[$0] ?? []) }
    }

    // Reference layout observed on the standard 500-song ENSPIRE catalogue:
    // https://github.com/reubenbijl/aiodisklavier/blob/main/docs/enspire-api.md
    // Require all IDs plus independently recognizable titles across two albums
    // before applying these ranges. Other catalogues must use their own albums.
    static func standardFactoryCatalogue(_ songs: [Song]) -> [Song]? {
        guard songs.count == 500, Set(songs.map(\.id)) == Set(1...500) else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0.title) })
        let anchors = [1: "Angel", 37: "Moon River", 257: "Turkish March", 297: "Clair de lune"]
        guard anchors.allSatisfy({ id, title in
            byID[id]?.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) else { return nil }
        let ranges: [(ClosedRange<Int>, String)] = [
            (1...64, "Pop"), (65...74, "Rock"), (75...131, "Jazz"),
            (132...141, "R&B / Soul"), (142...191, "Classical"),
            (192...204, "Country"), (205...231, "Holidays"), (232...249, "Soundtrack"),
            (250...299, "50 Greats for the Piano"), (300...489, "Lesson"), (490...500, "SmartKey")
        ]
        return songs.map { song in song.inCategory(ranges.first { $0.0.contains(song.id) }?.1) }
    }
    static func assignAlbums(_ songs: [Song], memberships: [Int: [String]]) -> [Song] {
        // Only a unique album membership is used. Do not lose or mislabel
        // tracks if a category read fails, is ambiguous or contains new IDs.
        songs.map { song in
            let categories = Set((memberships[song.id] ?? []).filter { !$0.isEmpty })
            return song.inCategory(categories.count == 1 ? categories.first : song.category)
        }
    }

    struct Device: Equatable, Sendable {
        let id: String
        let model: String
        let firmware: String
    }

    struct Playback: Equatable {
        let title: String
        let artist: String
        let state: String
        let positionSeconds: Double?
        let lengthSeconds: Double?
        let mainVolume: Int?
    }

    let address: String

    init(address raw: String) throws {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 4,
              components.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              components.allSatisfy({ $0.count <= 3 }),
              components.allSatisfy({ $0.count == 1 || $0.first != "0" }) else { throw Failure.invalidAddress }
        let octets = components.compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }),
              octets[0] == 10 ||
              (octets[0] == 172 && (16...31).contains(octets[1])) ||
              (octets[0] == 192 && octets[1] == 168) else { throw Failure.invalidAddress }
        address = octets.map(String.init).joined(separator: ".")
    }

    // Only the explicit, known operations below may reach the local device.
    enum Command: String {
        case identity = "static_info"
        case midiSettings = "settings.json"
        case catalogue = "get_song_list"
        case albums = "get_album_list"
        case albumSongs = "get_song_list_in_album"
        case status = "current_info"
        case play = "play_single_song"
        case resume = "play"
        case pause = "pause"
        case stop = "stop"
        case volume = "set_volume_main"
    }

    /// Keep all commands on the versioned local API, with validated parameters.
    func endpoint(_ command: Command, songID: Int? = nil, albumID: Int? = nil, volume: Int? = nil, rootIdentity: Bool = false) throws -> URL {
        var url = URLComponents()
        url.scheme = "http"
        url.host = address
        url.path = command == .midiSettings ? "/ctrl/settings.json" : (rootIdentity && command == .identity ? "/" : "/api/1.0/" + command.rawValue)
        if command == .catalogue || command == .play || command == .albums || command == .albumSongs {
            var query = [URLQueryItem(name: "group", value: "built_in_songs")]
            if let songID { query.append(URLQueryItem(name: "id", value: String(songID))) }
            if command == .albumSongs {
                guard let albumID, albumID > 0 else { throw Failure.invalidResponse }
                query.append(URLQueryItem(name: "album_id", value: String(albumID)))
            }
            url.queryItems = query
        } else if command == .volume {
            guard let volume, (0...100).contains(volume) else { throw Failure.invalidVolume }
            url.queryItems = [URLQueryItem(name: "_v", value: String(volume))]
        }
        guard let endpoint = url.url else { throw Failure.invalidAddress }
        return endpoint
    }

    private func request(_ command: Command, songID: Int? = nil, albumID: Int? = nil, volume: Int? = nil, rootIdentity: Bool = false, timeout: TimeInterval = 10) async throws -> Data {
        let endpoint = try self.endpoint(command, songID: songID, albumID: albumID, volume: volume, rootIdentity: rootIdentity)
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 0.5
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.unexpectedHTTPStatus(http.statusCode) }
        guard data.count <= 2_000_000 else { throw Failure.invalidResponse }
        return data
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func clean(_ data: Data) -> Data {
        var result = data
        while let last = result.last, last == 0 || last == 10 || last == 13 || last == 32 || last == 9 { result.removeLast() }
        return result
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        let data = clean(data)
        guard let object = try? JSONSerialization.jsonObject(with: data), let value = object as? [String: Any] else { throw Failure.invalidResponse }
        return value
    }

    private static func string(_ value: Any?) -> String {
        (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeDevice(_ data: Data) throws -> Device {
        let value = try object(data)
        let id = string(value["disklavier_id"])
        guard !id.isEmpty, id.uppercased().hasPrefix("DKV"),
              string(value["api_version"]) == "1.0" else { throw Failure.unidentifiedDevice }
        return Device(id: id, model: string(value["enspire_model"]), firmware: string(value["enspire_version"]))
    }

    static func decodeCatalogue(_ data: Data) throws -> [Song] {
        let value = try object(data)
        guard string(value["status"]) == "ok" else {
            if string(value["error_info"]).lowercased() == "no song" { throw Failure.noSongs }
            throw Failure.refused
        }
        guard let rows = value["song_list"] as? [[String: Any]] else { throw Failure.invalidResponse }
        var seen = Set<Int>()
        var songs = [Song]()
        for row in rows {
            let id = (row["song_id"] as? Int) ?? Int(string(row["song_id"]))
            let title = string(row["song_title"])
            guard let id, id > 0, !title.isEmpty, seen.insert(id).inserted else { continue }
            songs.append(Song(id: id, title: title, artist: string(row["song_artist"])))
        }
        guard !songs.isEmpty else { throw Failure.noSongs }
        return songs
    }

    static func decodeAlbums(_ data: Data) throws -> [Album] {
        let value = try object(data)
        guard string(value["status"]) == "ok", let rows = value["album_list"] as? [[String: Any]] else {
            throw Failure.invalidResponse
        }
        var seen = Set<Int>()
        return rows.compactMap { row in
            let id = (row["album_id"] as? Int) ?? Int(string(row["album_id"]))
            let title = string(row["album_title"])
            guard let id, id > 0, !title.isEmpty, title != "(Root)", seen.insert(id).inserted else { return nil }
            return Album(id: id, title: title)
        }
    }

    static func decodePlayback(_ data: Data) throws -> Playback {
        let value = try object(data)
        let state = string(value["playback_status"])
        guard !state.isEmpty else { throw Failure.invalidResponse }
        func seconds(_ input: Any?) -> Double? {
            let n = (input as? Double) ?? Double(string(input))
            guard let n, n.isFinite, n >= 0 else { return nil }
            return n / 1000
        }
        let rawVolume = (value["volume_main"] as? Int) ?? Int(string(value["volume_main"]))
        let mainVolume = rawVolume.flatMap { (0...100).contains($0) ? $0 : nil }
        return Playback(title: string(value["song_title"]), artist: string(value["song_artist"]), state: state,
                        positionSeconds: seconds(value["playback_position"]), lengthSeconds: seconds(value["song_length"]),
                        mainVolume: mainVolume)
    }

    // Transport commands on documented firmware return an empty response.
    // If a non-empty JSON envelope is supplied, require its explicit success.
    static func verifyTransport(_ data: Data) throws {
        guard !clean(data).isEmpty else { return }
        guard string(try object(data)["status"]) == "ok" else { throw Failure.refused }
    }

    func identify(timeout: TimeInterval = 10) async throws -> Device {
        do { return try Self.decodeDevice(await request(.identity, timeout: timeout)) }
        catch let failure as Failure {
            switch failure {
            case .unexpectedHTTPStatus(_), .invalidResponse, .unidentifiedDevice:
                // The owner's ENSPIRE 5.25.01 also serves device identity at its HTTP root.
                // Keep the address validation and no-redirect restrictions.
                return try Self.decodeDevice(await request(.identity, rootIdentity: true, timeout: timeout))
            default: throw failure
            }
        }
    }

    // Identity-only discovery. iOS requires a special entitlement for SSDP multicast;
    // a bounded unicast search on the iPad's directly connected local IPv4 subnet
    // needs only the already-declared Local Network permission.
    struct Located: Sendable {
        let address: String
        let device: Device
    }
    static func ipv4Number(_ value: String) -> UInt32? {
        let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 4 else { return nil }
        let numbers = pieces.compactMap { UInt8($0) }
        guard numbers.count == 4 else { return nil }
        return numbers.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    static func ipv4String(_ value: UInt32) -> String {
        [24, 16, 8, 0].map { String((value >> $0) & 255) }.joined(separator: ".")
    }
    static func discoveryAddresses(local: UInt32, mask: UInt32, preferred: String?) -> [String] {
        // Limit broad networks to the directly attached /24 containing this iPad.
        // On /25–/30 respect the actual network/broadcast boundaries.
        guard (try? ENSPIRECatalog(address: ipv4String(local))) != nil else { return [] }
        let effective = mask | 0xFFFFFF00
        let network = local & effective, broadcast = network | ~effective
        guard broadcast > network + 1 else { return [] }
        let preferredNumber = preferred.flatMap(ipv4Number)
        let candidates = (network + 1..<broadcast).filter { $0 != local }
        return candidates.sorted { a, b in
            if a == preferredNumber { return b != preferredNumber }
            if b == preferredNumber { return false }
            if let p = preferredNumber, p > network, p < broadcast {
                let da = abs(Int64(a) - Int64(p)), db = abs(Int64(b) - Int64(p))
                if da != db { return da < db }
            }
            return a < b
        }.map(ipv4String)
    }
    private static func localAddresses(preferred: String?) -> [String] {
        #if canImport(Darwin)
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var result: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let item = cursor {
            let interface = item.pointee
            cursor = interface.ifa_next
            guard let addr = interface.ifa_addr, let netmask = interface.ifa_netmask,
                  Int32(addr.pointee.sa_family) == AF_INET,
                  (interface.ifa_flags & UInt32(IFF_UP)) != 0,
                  (interface.ifa_flags & UInt32(IFF_LOOPBACK)) == 0,
                  String(cString: interface.ifa_name).hasPrefix("en") else { continue }
            let local = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            for address in discoveryAddresses(local: local, mask: mask, preferred: preferred) where !result.contains(address) {
                result.append(address)
            }
        }
        // iPad normally has one Wi-Fi interface. Avoid unbounded discovery.
        return Array(result.prefix(254))
        #else
        return []
        #endif
    }
    static func discover(preferred: String?, expectedID: String?) async throws -> Located {
        let candidates = localAddresses(preferred: preferred)
        guard !candidates.isEmpty else { throw Failure.discoveryUnavailable }
        var found: [Located] = []
        for offset in stride(from: 0, to: candidates.count, by: 16) {
            try Task.checkCancellation()
            let batch = Array(candidates[offset..<min(offset + 16, candidates.count)])
            let replies = await withTaskGroup(of: Located?.self, returning: [Located].self) { group in
                for address in batch {
                    group.addTask {
                        guard !Task.isCancelled, let candidate = try? ENSPIRECatalog(address: address),
                              let device = try? await candidate.identify(timeout: 1.2) else { return nil }
                        return Located(address: address, device: device)
                    }
                }
                var matches: [Located] = []
                for await reply in group {
                    if let reply {
                        matches.append(reply)
                        if let expectedID, reply.device.id == expectedID { group.cancelAll(); break }
                    }
                }
                return matches
            }
            if let expectedID, let match = replies.first(where: { $0.device.id == expectedID }) { return match }
            if expectedID == nil { found.append(contentsOf: replies) }
        }
        try Task.checkCancellation()
        if found.count == 1, let match = found.first { return match }
        if found.count > 1 { throw Failure.multiplePianos }
        throw Failure.pianoNotFound
    }

    // Read only MIDI routing fields from the controller state; never expose or
    // persist the entire settings document, which may contain private information.
    static func decodeMIDIRouting(_ data: Data) throws -> String {
        let root = try object(data)
        let allowed: [(String, String)] = [("midi_out_port", "Port"), ("midi_out_type", "Mode"), ("kbd_out_ch", "Channel")]
        func value(_ key: String, in dictionary: [String: Any], depth: Int) -> String? {
            guard depth < 5 else { return nil }
            if let raw = dictionary[key] {
                let text = (raw as? String ?? (raw as? NSNumber)?.stringValue ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, text.count <= 24, text.unicodeScalars.allSatisfy({
                    CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " +_-")).contains($0)
                }) { return text }
            }
            for child in dictionary.values {
                if let nested = child as? [String: Any], let result = value(key, in: nested, depth: depth + 1) { return result }
            }
            return nil
        }
        let fields = allowed.compactMap { key, label in value(key, in: root, depth: 0).map { label + ": " + $0 } }
        guard !fields.isEmpty else { throw Failure.invalidResponse }
        return fields.joined(separator: " · ")
    }
    func midiRouting() async throws -> String {
        try Self.decodeMIDIRouting(await request(.midiSettings, timeout: 3))
    }
    func songs() async throws -> [Song] {
        let base = try Self.decodeCatalogue(await request(.catalogue))
        // Match the fixed catalogue first for an immediate categorized view.
        if let standard = Self.standardFactoryCatalogue(base) { return Self.sortedSongs(standard) }
        // On varying firmware, read the actual album membership. A failure
        // leaves every original song available in the alphabetical list.
        let albums = (try? Self.decodeAlbums(await request(.albums, timeout: 2))) ?? []
        guard !albums.isEmpty else { return Self.sortedSongs(base) }
        var memberships: [Int: [String]] = [:]
        let candidates = Array(albums.prefix(24))
        // At most three simultaneous read-only requests to the piano.
        for start in stride(from: 0, to: candidates.count, by: 3) {
            if Task.isCancelled { break }
            let batch = candidates[start..<min(start + 3, candidates.count)]
            let results = await withTaskGroup(of: (String, [Song]).self) { group in
                for album in batch {
                    group.addTask {
                        let tracks = (try? Self.decodeCatalogue(await self.request(.albumSongs, albumID: album.id, timeout: 2))) ?? []
                        return (album.title, tracks)
                    }
                }
                var results: [(String, [Song])] = []
                for await result in group { results.append(result) }
                return results
            }
            for (category, tracks) in results {
                for song in tracks { memberships[song.id, default: []].append(category) }
            }
        }
        return Self.sortedSongs(Self.assignAlbums(base, memberships: memberships))
    }
    func playback() async throws -> Playback { try Self.decodePlayback(await request(.status)) }
    func play(_ song: Song) async throws {
        guard song.id > 0 else { throw Failure.invalidResponse }
        try Self.verifyTransport(await request(.play, songID: song.id))
    }
    func pause() async throws { try Self.verifyTransport(await request(.pause)) }
    func stop() async throws { try Self.verifyTransport(await request(.stop)) }
    func resume() async throws { try Self.verifyTransport(await request(.resume)) }
    func setMainVolume(_ volume: Int) async throws { try Self.verifyTransport(await request(.volume, volume: volume)) }
}

// Measured by the same CoreMIDI input parser that drives the live staff.
// Snapshots never send anything to the piano or reset the user's counters.
struct ENSPIREInputEvidence: Equatable {
    var packets = 0
    var sensing = 0
    var attacks = 0
    var releases = 0
    var sustain = 0

    static func + (lhs: Self, rhs: Self) -> Self {
        .init(packets: lhs.packets + rhs.packets, sensing: lhs.sensing + rhs.sensing,
              attacks: lhs.attacks + rhs.attacks, releases: lhs.releases + rhs.releases,
              sustain: lhs.sustain + rhs.sustain)
    }
    func since(_ before: Self) -> Self? {
        guard packets >= before.packets, sensing >= before.sensing,
              attacks >= before.attacks, releases >= before.releases, sustain >= before.sustain else { return nil }
        return .init(packets: packets - before.packets, sensing: sensing - before.sensing,
                     attacks: attacks - before.attacks, releases: releases - before.releases,
                     sustain: sustain - before.sustain)
    }
    var summary: String {
        "\(attacks) note on · \(releases) note off · \(sustain) CC64 · \(sensing) FE · \(packets) packets"
    }
}


// Native visualization consumes each decoded note-on independently of held-key
// snapshots. A note that is released in the same MIDI packet still appears.
struct ENSPIREVisualAttack: Equatable {
    let source: UInt32
    let channel: Int
    let pitch: Int
    let onset: Double
    let receivedAt: Double
}
struct ENSPIREVisualHistory: Equatable {
    private(set) var bySource: [UInt32: [ENSPIREVisualAttack]] = [:]

    mutating func record(_ attacks: [ENSPIREVisualAttack]) {
        for attack in attacks where (21...108).contains(attack.pitch) && attack.onset.isFinite && attack.receivedAt.isFinite {
            bySource[attack.source, default: []].append(attack)
            if let count = bySource[attack.source]?.count, count > 128 {
                bySource[attack.source]?.removeFirst(count - 128)
            }
        }
    }
    mutating func retainSources(_ sources: Set<UInt32>) {
        bySource = bySource.filter { sources.contains($0.key) }
    }
    func attacks(sources: Set<UInt32>, since: Double) -> [ENSPIREVisualAttack] {
        let eligible = sources.flatMap { bySource[$0, default: []] }
            .filter { $0.receivedAt >= since }
            .sorted { a, b in
                if a.onset != b.onset { return a.onset < b.onset }
                if a.receivedAt != b.receivedAt { return a.receivedAt < b.receivedAt }
                if a.source != b.source { return a.source < b.source }
                return a.pitch < b.pitch
            }
        return Array(eligible.suffix(128))
    }
    // A compact phrase preview, rather than a permanent score of manual playing.
    // Keep an older attack only when that same pitch is still physically held.
    static func staffAttacks(held: Set<Int>, attacks: [ENSPIREVisualAttack], now: Double,
                             retention: Double = 1.5) -> [ENSPIREVisualAttack] {
        let eligible = attacks.filter { now >= $0.receivedAt && (21...108).contains($0.pitch) }
        var latestHeld = Set<Int>()
        var visible: [ENSPIREVisualAttack] = []
        for attack in eligible.reversed() {
            let recent = now - attack.receivedAt <= retention
            let newestHeld = held.contains(attack.pitch) && latestHeld.insert(attack.pitch).inserted
            if recent || newestHeld { visible.append(attack) }
        }
        return Array(visible.reversed())
    }
    static func visiblePitches(held: Set<Int>, attacks: [ENSPIREVisualAttack], now: Double,
                               minimumFlash: Double = 0.18) -> Set<Int> {
        // Key highlights linger briefly to make even extremely short attacks
        // visible on a display; no note is sent to any MIDI destination.
        let flashed = attacks.filter { now >= $0.receivedAt && now - $0.receivedAt <= minimumFlash }
            .map(\.pitch)
        return Set(held.union(flashed).filter { (21...108).contains($0) })
    }
}
