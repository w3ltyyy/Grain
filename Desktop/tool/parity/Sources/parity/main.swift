import Foundation
import CryptoKit
import GrainCore
import GrainRelease
import GrainMetadata
import GrainLibrary

// Copies of the app-level types, the same Codable shape as in App/ and Shared/.
struct ChoiceMemory: Codable, Equatable {
    struct Choice: Codable, Equatable { var voiceKey: String; var tier: QualityTier; var at: Date? = nil }
    var perTitle: [String: Choice] = [:]
    var learned: [String: Int] = [:]
    var pinned: [String: TorrentCandidate]?
}
struct ProfileLook: Codable, Hashable { var emoji: String; var pattern: Int; var color: Int }
struct Profile: Codable {
    var name: String?; var tint: Int?; var renamedAt: Date?; var look: ProfileLook?; var ageLimit: Int?
    var history: WatchHistory; var watchlist: Watchlist; var memory: ChoiceMemory
    var removedHistory: [String: Date]; var removedWatchlist: [String: Date]
}
struct SourceConfig: Codable { let id: UUID; var kind: String; var name: String; var address: String; var isEnabled: Bool; var trackers: [String] }
struct Shared: Codable { var list: [SourceConfig]; var keys: [String: String]; var changedAt: Date }
struct Snapshot: Codable {
    var device: String; var deviceName: String; var savedAt: Date; var profiles: [String: Profile]
    var deletedProfiles: [String: Date]?; var activeProfile: String?; var sources: Shared?
}

func lookHash(_ seed: String) -> ProfileLook {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return ProfileLook(emoji: ["🍿", "🎬", "🦊", "🐼", "👻", "🤖", "👽", "🐸", "🐙", "🦖", "🐱", "🐶", "🐵", "🐯", "🐨", "🦉", "🐧", "🦄", "🦁", "🐰", "🐻", "🐮", "🦈", "🐢", "😎", "🤠", "🥷", "🧙", "🦸", "🧛", "🤡", "😺", "🌵", "🌙", "⭐️", "🔥", "🍕", "🍩", "🍒", "🥑", "🍉", "🌮", "🚀", "🎸", "🎮", "🎩", "🛸", "🏄"][Int(hash % 48)],
                       pattern: Int((hash >> 16) % 8), color: Int((hash >> 32) % 10))
}

func makeSnapshot() -> Snapshot {
    let item = MediaSummary(id: 95396, kind: .tv, title: "Разделение", originalTitle: "Severance", overview: "o", posterPath: "/p.jpg", backdropPath: "/b.jpg", date: "2022-02-17", voteAverage: 8.4, genreIDs: [18, 9648], voteCount: 10)
    let title = "Разделение / Severance / Сезон: 1 / Серии: 1-9 из 9 [2022, WEB-DL 1080p] MVO (LostFilm) + Original + Sub"
    let cand = TorrentCandidate(infoHash: InfoHash("0123456789abcdef0123456789abcdef01234567")!, title: title, tracker: .rutracker,
        magnet: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", sizeBytes: 12_000_000_000, seeders: 40, leechers: 3,
        publishedAt: Date(timeIntervalSince1970: 1_700_000_000.5), pageURL: URL(string: "https://example.org/t/1"),
        parsed: ReleaseParser().parse(title: title, tracker: .rutracker), mirrors: [Tracker("rutor")])
    var history = WatchHistory()
    history.record(WatchProgress(titleKey: "tv:95396", item: item, title: "Разделение", season: 1, episode: 2, position: 600.25, duration: 3000, updatedAt: Date(timeIntervalSince1970: 1_790_000_000), candidate: cand, voice: "LostFilm"))
    history.record(WatchProgress(titleKey: "movie:10378", item: nil, title: "Big Buck Bunny", season: nil, episode: nil, position: 590, duration: 596, updatedAt: Date(timeIntervalSince1970: 1_790_000_100), candidate: cand, voice: nil))
    var watchlist = Watchlist()
    _ = watchlist.toggle(item, now: Date(timeIntervalSince1970: 1_790_000_200))
    let memory = ChoiceMemory(perTitle: ["tv:95396": .init(voiceKey: "studio:lostfilm", tier: .fullHD, at: Date(timeIntervalSince1970: 1_790_000_300))],
                              learned: ["studio:lostfilm": 2], pinned: ["tv:95396": cand])
    let profile = Profile(name: "Маша", tint: 2, renamedAt: Date(timeIntervalSince1970: 1_780_000_000), look: ProfileLook(emoji: "🐙", pattern: 3, color: 4), ageLimit: -1,
                          history: history, watchlist: watchlist, memory: memory,
                          removedHistory: ["movie:603": Date(timeIntervalSince1970: 1_789_000_000)], removedWatchlist: [:])
    let snapshot = Snapshot(device: "abcd1234", deviceName: "iPhone", savedAt: Date(timeIntervalSince1970: 1_790_001_000),
        profiles: ["main": profile], deletedProfiles: ["old": Date(timeIntervalSince1970: 1_700_000_000)], activeProfile: "main",
        sources: Shared(list: [SourceConfig(id: UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!, kind: "jacred", name: "jacred.example.org", address: "https://jacred.example.org", isEnabled: true, trackers: [])],
                        keys: ["E621E1F8-C36C-495A-93FC-0C247A3E6E5F": "secret"], changedAt: Date(timeIntervalSince1970: 1_790_000_400)))
    return snapshot
}

let args = CommandLine.arguments
let dir = URL(fileURLWithPath: args.count > 2 ? args[2] : ".")
let key = SymmetricKey(data: Data((0..<32).map { UInt8($0) }))
let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]

switch args[1] {
case "golden":
    try golden()
case "write":
    let snapshot = makeSnapshot()
    let plain = try enc.encode(snapshot)
    try plain.write(to: dir.appendingPathComponent("swift_snapshot.json"))
    let packed = try (plain as NSData).compressed(using: .zlib) as Data
    try AES.GCM.seal(packed, using: key).combined!.write(to: dir.appendingPathComponent("swift_sealed.bin"))
    let code = "K7Q2M9XD"
    let lookup = SHA256.hash(data: Data("grain-pair-id-v1:\(code)".utf8)).map { String(format: "%02x", $0) }.joined()
    let pairKey = SHA256.hash(data: Data("grain-pair-key-v1:\(code)".utf8)).map { String(format: "%02x", $0) }.joined()
    let looks = ["main", "a1b2c3", "Профиль"].map { (s: String) -> [String: Any] in let l = lookHash(s); return ["seed": s, "emoji": l.emoji, "pattern": l.pattern, "color": l.color] }
    let extra: [String: Any] = ["lookup": lookup, "pairKey": pairKey, "looks": looks]
    try JSONSerialization.data(withJSONObject: extra, options: [.sortedKeys]).write(to: dir.appendingPathComponent("swift_misc.json"))
    print("written")
case "check":
    // What the Dart side wrote must decode with the strict Swift types.
    let sealed = try Data(contentsOf: dir.appendingPathComponent("grain_dart_sealed.bin"))
    let opened = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
    let plain = (try? (opened as NSData).decompressed(using: .zlib) as Data) ?? opened
    let snapshot = try JSONDecoder().decode(Snapshot.self, from: plain)
    let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/fixtures/sync/swift_snapshot.json").standardized
    let mine = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtures))
    let a = try enc.encode(snapshot.profiles), b = try enc.encode(mine.profiles)
    print(a == b ? "profiles identical" : "profiles DIFFER")
    print("history entries:", snapshot.profiles["main"]!.history.entries.count, "sources:", snapshot.sources?.list.count ?? -1)
    if a != b {
        try a.write(to: dir.appendingPathComponent("dart_profiles_reencoded.json"))
        try b.write(to: dir.appendingPathComponent("swift_profiles.json"))
    }
case "iphone":
    // Plays an iPhone: redeem the code shown by Desktop, join the space,
    // upload a snapshot, read Desktop's with the strict types.
    let server = URL(string: args[2])!, code = args[3]
    let lookup = SHA256.hash(data: Data("grain-pair-id-v1:\(code)".utf8)).map { String(format: "%02x", $0) }.joined()
    let pairKey = SymmetricKey(data: SHA256.hash(data: Data("grain-pair-key-v1:\(code)".utf8)))
    let (passData, _) = try await URLSession.shared.data(from: server.appendingPathComponent("pairings/\(lookup)"))
    struct Pass: Codable { let s: String; let k: String; let n: String? }
    let pass = try JSONDecoder().decode(Pass.self, from: try AES.GCM.open(AES.GCM.SealedBox(combined: passData), using: pairKey))
    var b64 = pass.k.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b64.count % 4 != 0 { b64 += "=" }
    let spaceKey = SymmetricKey(data: Data(base64Encoded: b64)!)
    print("joined space of", pass.n ?? "?")
    var snapshot = makeSnapshot(); snapshot.device = "iphone01"; snapshot.deviceName = "iPhone Маши"
    if args.count > 4, args[4] == "empty" { snapshot.profiles = [:]; snapshot.deletedProfiles = nil; snapshot.sources = nil }
    let packed = try (try enc.encode(snapshot) as NSData).compressed(using: .zlib) as Data
    var put = URLRequest(url: server.appendingPathComponent("spaces/\(pass.s)/devices/iphone01"))
    put.httpMethod = "PUT"; put.httpBody = try AES.GCM.seal(packed, using: spaceKey).combined!
    let (_, putReply) = try await URLSession.shared.data(for: put)
    print("uploaded:", (putReply as! HTTPURLResponse).statusCode)
    for _ in 0..<20 {
        let (data, _) = try await URLSession.shared.data(from: URL(string: server.absoluteString + "spaces/\(pass.s)?since=0")!)
        struct Remote: Decodable { let device: String; let blob: Data }
        struct Reply: Decodable { let snapshots: [Remote] }
        let others = try JSONDecoder().decode(Reply.self, from: data).snapshots.filter { $0.device != "iphone01" }
        if let other = others.first {
            let opened = try AES.GCM.open(AES.GCM.SealedBox(combined: other.blob), using: spaceKey)
            let plain = (try? (opened as NSData).decompressed(using: .zlib) as Data) ?? opened
            let desktop = try JSONDecoder().decode(Snapshot.self, from: plain)
            print("desktop snapshot decoded:", desktop.deviceName, "viewers:", desktop.profiles.map { "\($0.value.name ?? "-"): \($0.value.history.entries.count) in history, \($0.value.watchlist.entries.count) later" }.sorted())
            exit(0)
        }
        try await Task.sleep(for: .seconds(3))
    }
    print("desktop snapshot not found")
default: break
}
