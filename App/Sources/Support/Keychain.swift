import Foundation
import Security

/// Хранение секретов: ключ индексатора и токен GitHub для обновлений.
///
/// На iPhone — в связке ключей. В `UserDefaults` им не место: тот лежит
/// открытым plist-файлом и попадает в резервные копии как есть.
///
/// На Mac — в файле только для этого пользователя. Приложение подписано
/// без сертификата разработчика, и связка ключей узнаёт его по отпечатку
/// конкретной сборки: после каждого обновления она снова спрашивала пароль
/// входа, и «Всегда разрешать» не помогало. Когда появится подпись Developer
/// ID, Mac можно вернуть в связку ключей.
enum Keychain {
    private static let service = "app.grain.Grain"

    static func string(for account: String) -> String? {
        #if os(macOS)
        return SecretFile.read()[account]
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return SecretFile.read()[account] }
        return String(data: data, encoding: .utf8)
        #endif
    }

    static func set(_ value: String?, for account: String) {
        #if os(macOS)
        var secrets = SecretFile.read()
        secrets[account] = (value?.isEmpty ?? true) ? nil : value
        SecretFile.write(secrets)
        #else
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)

        var secrets = SecretFile.read()
        secrets[account] = nil
        guard let value, !value.isEmpty else {
            SecretFile.write(secrets)
            return
        }

        var attributes = base
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        // Связка ключей отказала (например, у сборки без подписи) — секрет
        // не теряется молча, а ложится в закрытый файл приложения.
        if SecItemAdd(attributes as CFDictionary, nil) != errSecSuccess {
            secrets[account] = value
        }
        SecretFile.write(secrets)
        #endif
    }
}

/// `Application Support/…/secrets.plist` с правами 600: читать и менять
/// может только владелец. На Mac — основное хранилище, на iPhone — запасное,
/// если связка ключей недоступна.
private enum SecretFile {
    private static let url = AppFolder.root.appendingPathComponent("secrets.plist")

    static func read() -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let secrets = try? PropertyListDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return secrets
    }

    static func write(_ secrets: [String: String]) {
        let manager = FileManager.default
        if secrets.isEmpty {
            try? manager.removeItem(at: url)
            return
        }
        guard let data = try? PropertyListEncoder().encode(secrets) else { return }
        // Файл создаётся сразу с правами 600 — без мгновения, когда его
        // могут прочитать другие.
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // Запись в тот же файл, а не через временный: у временного были
        // бы обычные права.
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        try? handle.truncate(atOffset: 0)
        try? handle.write(contentsOf: data)
    }
}
