import CryptoKit
import Foundation
import LocalAuthentication

/// PIN взрослых: без него из детского профиля не выйти, а зрителей и
/// настройки не изменить.
///
/// Хранится не сам PIN, а его хеш с солью; на связанные устройства он
/// уезжает вместе с библиотекой, зашифрованным.
@MainActor
@Observable
final class ParentalLock {

    struct Record: Codable, Equatable {
        var salt: Data
        /// `nil` — PIN снят.
        var hash: Data?
        var changedAt: Date
    }

    private(set) var record: Record?
    /// До какого времени ввод закрыт после пяти ошибок.
    private(set) var blockedUntil: Date?
    @ObservationIgnored var onChange: (() -> Void)?

    static let length = 4
    private static let account = "parentalLock"
    private static let failuresKey = "parentalFailures"
    private static let blockedKey = "parentalBlockedUntil"

    init() {
        record = Keychain.string(for: Self.account)
            .flatMap { Data(base64Encoded: $0) }
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        blockedUntil = UserDefaults.standard.object(forKey: Self.blockedKey) as? Date
    }

    var isSet: Bool { record?.hash != nil }
    var isBlocked: Bool { blockedUntil.map { $0 > Date() } ?? false }

    func set(_ pin: String) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        store(Record(salt: salt, hash: Self.hash(pin, salt: salt), changedAt: Date()))
        forgive()
        onChange?()
    }

    /// Детей больше нет — PIN не нужен.
    func remove() {
        guard isSet else { return }
        store(Record(salt: Data(), hash: nil, changedAt: Date()))
        forgive()
        onChange?()
    }

    func verify(_ pin: String) -> Bool {
        guard !isBlocked, let record, let hash = record.hash else { return false }
        if Self.hash(pin, salt: record.salt) == hash {
            forgive()
            return true
        }
        let defaults = UserDefaults.standard
        let failures = defaults.integer(forKey: Self.failuresKey) + 1
        defaults.set(failures, forKey: Self.failuresKey)
        // После пяти ошибок — минута, дальше дольше: четыре цифры можно и
        // перебрать.
        if failures >= 5 {
            let pause = min(3600, 60 * pow(2, Double(failures - 5)))
            blockedUntil = Date().addingTimeInterval(pause)
            defaults.set(blockedUntil, forKey: Self.blockedKey)
        }
        return false
    }

    private func forgive() {
        blockedUntil = nil
        UserDefaults.standard.removeObject(forKey: Self.failuresKey)
        UserDefaults.standard.removeObject(forKey: Self.blockedKey)
    }

    /// Забытый PIN на единственном устройстве — паролем самого устройства.
    static func confirmOwner(reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    private static func hash(_ pin: String, salt: Data) -> Data {
        let key = SymmetricKey(data: Data(pin.utf8))
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, outputByteCount: 32).withUnsafeBytes { Data($0) }
    }

    private func store(_ record: Record) {
        self.record = record
        Keychain.set((try? JSONEncoder().encode(record))?.base64EncodedString(), for: Self.account)
    }

    /// PIN с другого устройства: побеждает более новый.
    func absorb(_ other: Record) {
        guard other.changedAt > (record?.changedAt ?? .distantPast) else { return }
        store(other)
        forgive()
    }
}
