import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The ENSPIRE's versioned local API exposes catalogue metadata and transport,
// not the music file or note stream. Never infer notes from a song title.
struct ENSPIRECatalog {
    enum Failure: LocalizedError {
        case invalidAddress, invalidResponse, unidentifiedDevice, refused, noSongs, invalidVolume
        case unexpectedHTTPStatus(Int)
        var errorDescription: String? {
            switch self {
            case .invalidAddress: return "Enter the piano's private IPv4 address, for example 192.168.1.25."
            case .invalidResponse: return "Unexpected reply. Check the ENSPIRE firmware and local network access."
            case .unexpectedHTTPStatus(let code): return "Piano returned HTTP \(code)."
            case .unidentifiedDevice: return "The address did not identify itself as an ENSPIRE."
            case .refused: return "The piano declined the request. Check the controller and connection."
            case .noSongs: return "The piano reported no built-in songs."
            case .invalidVolume: return "Piano volume must be between 0 and 100."
            }
        }
    }

    struct Song: Identifiable, Equatable {
        let id: Int
        let title: String
    }

    struct Device: Equatable {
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
        case catalogue = "get_song_list"
        case status = "current_info"
        case play = "play_single_song"
        case resume = "play"
        case pause = "pause"
        case stop = "stop"
        case volume = "set_volume_main"
    }

    /// Keep all commands on the versioned local API, with validated parameters.
    func endpoint(_ command: Command, songID: Int? = nil, volume: Int? = nil, rootIdentity: Bool = false) throws -> URL {
        var url = URLComponents()
        url.scheme = "http"
        url.host = address
        url.path = rootIdentity && command == .identity ? "/" : "/api/1.0/" + command.rawValue
        if command == .catalogue || command == .play {
            var query = [URLQueryItem(name: "group", value: "built_in_songs")]
            if let songID { query.append(URLQueryItem(name: "id", value: String(songID))) }
            url.queryItems = query
        } else if command == .volume {
            guard let volume, (0...100).contains(volume) else { throw Failure.invalidVolume }
            url.queryItems = [URLQueryItem(name: "_v", value: String(volume))]
        }
        guard let endpoint = url.url else { throw Failure.invalidAddress }
        return endpoint
    }

    private func request(_ command: Command, songID: Int? = nil, volume: Int? = nil, rootIdentity: Bool = false) async throws -> Data {
        let endpoint = try self.endpoint(command, songID: songID, volume: volume, rootIdentity: rootIdentity)
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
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
            songs.append(Song(id: id, title: title))
        }
        guard !songs.isEmpty else { throw Failure.noSongs }
        return songs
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

    func identify() async throws -> Device {
        do { return try Self.decodeDevice(await request(.identity)) }
        catch let failure as Failure {
            switch failure {
            case .unexpectedHTTPStatus(_), .invalidResponse, .unidentifiedDevice:
                // The owner's ENSPIRE 5.25.01 also serves device identity at its HTTP root.
                // Keep the address validation and no-redirect restrictions.
                return try Self.decodeDevice(await request(.identity, rootIdentity: true))
            default: throw failure
            }
        }
    }
    func songs() async throws -> [Song] { try Self.decodeCatalogue(await request(.catalogue)) }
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
