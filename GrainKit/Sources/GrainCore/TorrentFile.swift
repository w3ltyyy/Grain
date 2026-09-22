import Foundation

/// Файл внутри раздачи.
///
/// Живёт в ядре, а не в слое движка: по этим именам раскладываются серии,
/// и модулю разбора нужен тот же тип, что отдаёт движок.
public struct TorrentFile: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let path: String
    public let length: Int64

    public init(id: Int, path: String, length: Int64) {
        self.id = id
        self.path = path
        self.length = length
    }

    private enum CodingKeys: String, CodingKey { case id, path, length }

    /// Движок помечает все три поля как `omitempty`: у файла нулевой
    /// длины поля `length` в ответе нет вовсе. Такие файлы в раздачах
    /// встречаются, и строгое декодирование уронило бы разбор всей раздачи.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        length = try c.decodeIfPresent(Int64.self, forKey: .length) ?? 0
    }

    /// Имя без каталогов — для показа в списке.
    public var name: String { (path as NSString).lastPathComponent }

    public var fileExtension: String {
        (path as NSString).pathExtension.lowercased()
    }

    /// Похоже ли на видео, которое имеет смысл открывать.
    public var isPlayableVideo: Bool {
        ["mkv", "mp4", "avi", "ts", "m2ts", "mov", "m4v", "webm", "mpg", "mpeg", "wmv"]
            .contains(fileExtension)
    }

    public var isSubtitle: Bool {
        ["srt", "ass", "ssa", "sub", "vtt", "idx"].contains(fileExtension)
    }

    /// Звуковая дорожка отдельным файлом.
    ///
    /// Встречается чаще, чем кажется: часть раздач кладёт перевод рядом
    /// с видео, а не внутрь контейнера, и без такой дорожки у зрителя
    /// останется только оригинальный звук.
    public var isExternalAudio: Bool {
        ["ac3", "eac3", "dts", "mka", "aac", "flac", "mp3", "wav", "dtshd"]
            .contains(fileExtension)
    }

    /// Сэмплы и обрывки, которые не надо показывать как серии.
    public var looksLikeSample: Bool {
        let lowered = path.lowercased()
        if lowered.contains("sample") || lowered.contains("сэмпл") { return true }
        return isPlayableVideo && length < 100 << 20
    }
}
