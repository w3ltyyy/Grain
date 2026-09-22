import Foundation
import GrainCore

/// Обёртка для замеров: даёт стенду прогнать те же словари, что и парсер,
/// не открывая внутренности сканера наружу.
public struct TokenScannerProbe {
    private let scanner: TokenScanner
    public init(_ title: String) { scanner = TokenScanner(title) }

    public func probeAll() -> Int {
        var hits = 0
        if scanner.firstMatch(Dictionaries.resolutions) != nil { hits += 1 }
        if scanner.firstMatch(Dictionaries.sources) != nil { hits += 1 }
        if scanner.firstMatch(Dictionaries.codecs) != nil { hits += 1 }
        if scanner.firstMatch(Dictionaries.dynamicRanges) != nil { hits += 1 }
        for (token, _) in Dictionaries.flags where scanner.has(token) { hits += 1 }
        for (name, _) in Dictionaries.studios where scanner.has(name) { hits += 1 }
        return hits
    }
}
