import Foundation

/// Идентификатор торрента из магнит-ссылки.
///
/// Нужен отдельным типом, потому что один и тот же торрент приходит от
/// индексатора многократно — в замере по живой выдаче 43% результатов
/// оказались дублями, — а записан хеш бывает по-разному: сорока символами
/// hex или тридцатью двумя base32, в любом регистре.
public struct InfoHash: Sendable, Hashable, Codable, CustomStringConvertible {
    /// Всегда 40 символов hex в верхнем регистре.
    public let value: String

    public var description: String { value }

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.count == 40, trimmed.allSatisfy(\.isHexDigit) {
            value = trimmed
        } else if trimmed.count == 32, let hex = Self.base32ToHex(trimmed) {
            value = hex
        } else {
            return nil
        }
    }

    /// Достаёт хеш из магнит-ссылки: `magnet:?xt=urn:btih:<hash>&dn=...`
    public static func fromMagnet(_ magnet: String) -> InfoHash? {
        guard let range = magnet.range(of: "btih:", options: .caseInsensitive)
        else { return nil }
        let tail = magnet[range.upperBound...]
        let token = tail.prefix { $0 != "&" && $0 != "/" && !$0.isWhitespace }
        return InfoHash(String(token))
    }

    private static let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// 32 символа base32 — это те же 160 бит, что и 40 символов hex.
    private static func base32ToHex(_ s: String) -> String? {
        var bits: [Character] = []
        bits.reserveCapacity(160)
        for ch in s {
            guard let index = base32Alphabet.firstIndex(of: ch) else { return nil }
            let binary = String(index, radix: 2)
            bits.append(contentsOf: String(repeating: "0", count: 5 - binary.count))
            bits.append(contentsOf: binary)
        }
        guard bits.count >= 160 else { return nil }

        var hex = ""
        hex.reserveCapacity(40)
        for start in stride(from: 0, to: 160, by: 4) {
            guard let nibble = Int(String(bits[start..<start + 4]), radix: 2)
            else { return nil }
            hex.append(String(nibble, radix: 16, uppercase: true))
        }
        return hex
    }
}
