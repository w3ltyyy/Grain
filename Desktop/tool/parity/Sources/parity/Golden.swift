import Foundation
import GrainCore
import GrainRelease
import GrainMetadata
import GrainLibrary

// Golden output for the Dart port of GrainRelease.
func golden() throws {
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../../GrainKit/Tests/GrainReleaseTests/Fixtures/").standardized.path + "/"
struct Entry: Decodable { let title: String; let tracker: String; let sizeBytes: Int64; let imdbID: String?; let runtimeMinutes: Int? }
let corpus = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: URL(fileURLWithPath: root + "corpus.json")))
let parser = ReleaseParser()
let prefs = RankingPreferences(maxSizeBytes: 40_000_000_000)
var parsedOut: [[String: Any]] = []
var candidates: [String: [TorrentCandidate]] = [:]
for (i, e) in corpus.enumerated() {
    let hints = ParseHints(sizeBytes: e.sizeBytes, runtimeMinutes: e.runtimeMinutes)
    let parsed = parser.parse(title: e.title, tracker: e.tracker, hints: hints)
    let hex = String(format: "%040X", i + 1)
    let c = TorrentCandidate(infoHash: InfoHash(hex)!, title: e.title, tracker: Tracker(e.tracker), magnet: "magnet:?xt=urn:btih:\(hex)",
                             sizeBytes: e.sizeBytes, seeders: (i * 37) % 211, leechers: (i * 13) % 50, parsed: parsed)
    // Sets come out in random order: sort them, so the file is stable.
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(parsed)) as! [String: Any]
    for key in ["flags", "subtitleLanguages"] { json[key] = (json[key] as? [String])?.sorted() }
    parsedOut.append(["parsed": json, "score": Ranker().score(c, preferences: prefs).total, "identities": c.parsed.voices.filter { $0.kind != .subtitles }.map { VoiceIdentity(track: $0).key }])
    candidates[e.imdbID ?? "none", default: []].append(c)
}
var options: [String: Any] = [:]
for (imdb, list) in candidates where list.count > 3 {
    let built = WatchOptionsBuilder().build(from: list, preferences: prefs)
    options[imdb] = built.voices.map { v in
        ["key": v.identity.key, "label": v.identity.label, "recommended": v.recommendedTier.rawValue,
         "tiers": v.tiers.map { t in ["tier": t.tier.rawValue, "hashes": t.all.map(\.infoHash.value)] }] as [String: Any]
    }
}
struct FileList: Decodable { let name: String; let files: [TorrentFile]; let expectedEpisodeCount: Int? }
let lists = try JSONDecoder().decode([FileList].self, from: Data(contentsOf: URL(fileURLWithPath: root + "filelists.json")))
var layouts: [[String: Any]] = []
for list in lists {
    let layout = EpisodeMatcher().match(files: list.files, expectedEpisodeCount: list.expectedEpisodeCount)
    layouts.append(["name": list.name,
                    "episodes": layout.episodes.map { ["season": $0.season as Any, "episode": $0.episode, "id": $0.video.id] },
                    "extras": layout.extras.map(\.id), "unmatched": layout.unmatched.map(\.id)])
}
let out: [String: Any] = ["parsed": parsedOut, "options": options, "layouts": layouts]
let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("ok", parsedOut.count, options.count, layouts.count, data.count)
}
