import CryptoKit
import Foundation

/// Что внутри файла `.torrent`: хеш, название, размер и трекеры.
///
/// Разбор не строит дерево: файл чужой, и достаточно пройти по ключам,
/// пропуская остальное.
public struct TorrentFileInfo: Sendable {
    public let hash: String
    public private(set) var name: String?
    /// Сколько весят все файлы.
    public private(set) var size: Int64 = 0
    public private(set) var trackers: [String] = []
    public private(set) var webSeeds: [String] = []

    public init?(_ data: Data) {
        let bytes = [UInt8](data)
        var info: Range<Int>?
        var name: String?
        var trackers: [String] = []
        var webSeeds: [String] = []
        let whole = Self.entries(bytes, 0..<bytes.count) { key, range in
            switch key {
            case "info": info = range
            case "announce": trackers = [Self.string(bytes, range)].compactMap { $0 } + trackers
            case "announce-list": trackers += Self.strings(bytes, range)
            case "url-list": webSeeds = Self.strings(bytes, range)
            default: break
            }
        }
        guard whole, let info else { return nil }

        var size: Int64 = 0
        // Без кусков первой версии раздачу не собрать: движок знает только её.
        var hasPieces = false
        let valid = Self.entries(bytes, info) { key, range in
            switch key {
            case "name": if name == nil { name = Self.string(bytes, range) }
            case "name.utf-8": name = Self.string(bytes, range) ?? name
            case "length": size += Self.integer(bytes, range) ?? 0
            case "pieces": hasPieces = true
            case "files":
                Self.elements(bytes, range) { file in
                    _ = Self.entries(bytes, file) { key, range in
                        if key == "length" { size += Self.integer(bytes, range) ?? 0 }
                    }
                }
            default: break
            }
        }
        guard valid, hasPieces else { return nil }
        hash = Insecure.SHA1.hash(data: bytes[info]).map { String(format: "%02x", $0) }.joined()
        self.name = name.flatMap { $0.isEmpty ? nil : $0 }
        self.size = max(0, size)
        var seen: Set<String> = []
        self.trackers = trackers.filter { $0.contains("://") && seen.insert($0).inserted }
        self.webSeeds = webSeeds.filter { $0.lowercased().hasPrefix("http") }
    }

    // MARK: - Бенкодирование

    /// Обходит словарь. `false` — это не словарь или он обрывается.
    private static func entries(_ bytes: [UInt8], _ range: Range<Int>, _ visit: (String, Range<Int>) -> Void) -> Bool {
        guard range.lowerBound < range.upperBound, bytes[range.lowerBound] == UInt8(ascii: "d") else { return false }
        var index = range.lowerBound + 1
        while index < range.upperBound, bytes[index] != UInt8(ascii: "e") {
            guard let key = stringRange(bytes, &index) else { return false }
            let start = index
            guard skip(bytes, &index) else { return false }
            visit(String(decoding: bytes[key], as: UTF8.self), start..<index)
        }
        return index < range.upperBound
    }

    private static func elements(_ bytes: [UInt8], _ range: Range<Int>, _ visit: (Range<Int>) -> Void) {
        guard !range.isEmpty, bytes[range.lowerBound] == UInt8(ascii: "l") else { return }
        var index = range.lowerBound + 1
        while index < range.upperBound, bytes[index] != UInt8(ascii: "e") {
            let start = index
            guard skip(bytes, &index) else { return }
            visit(start..<index)
        }
    }

    private static func string(_ bytes: [UInt8], _ range: Range<Int>) -> String? {
        var index = range.lowerBound
        return stringRange(bytes, &index).map { String(decoding: bytes[$0], as: UTF8.self) }
    }

    /// Строка или список, в том числе вложенный: `announce-list` — список
    /// списков, `url-list` бывает и строкой.
    private static func strings(_ bytes: [UInt8], _ range: Range<Int>, depth: Int = 0) -> [String] {
        if let single = string(bytes, range) { return [single] }
        guard depth < 4 else { return [] }
        var result: [String] = []
        elements(bytes, range) { result += strings(bytes, $0, depth: depth + 1) }
        return result
    }

    private static func integer(_ bytes: [UInt8], _ range: Range<Int>) -> Int64? {
        guard range.count > 2, bytes[range.lowerBound] == UInt8(ascii: "i") else { return nil }
        return Int64(String(decoding: bytes[(range.lowerBound + 1)..<(range.upperBound - 1)], as: UTF8.self))
    }

    private static func stringRange(_ bytes: [UInt8], _ index: inout Int) -> Range<Int>? {
        var length = 0
        var digits = 0
        while index < bytes.count, (48...57).contains(bytes[index]), digits < 10 {
            length = length * 10 + Int(bytes[index] - 48)
            index += 1
            digits += 1
        }
        guard digits > 0, index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
        index += 1
        guard length <= bytes.count - index else { return nil }
        let range = index..<(index + length)
        index += length
        return range
    }

    /// Пропускает одно значение. Вложенность ограничена: файл чужой.
    private static func skip(_ bytes: [UInt8], _ index: inout Int, depth: Int = 0) -> Bool {
        guard index < bytes.count, depth < 64 else { return false }
        switch bytes[index] {
        case UInt8(ascii: "i"):
            while index < bytes.count, bytes[index] != UInt8(ascii: "e") { index += 1 }
            index += 1
            return index <= bytes.count
        case UInt8(ascii: "l"), UInt8(ascii: "d"):
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "e") {
                guard skip(bytes, &index, depth: depth + 1) else { return false }
            }
            index += 1
            return index <= bytes.count
        default:
            return stringRange(bytes, &index) != nil
        }
    }
}
