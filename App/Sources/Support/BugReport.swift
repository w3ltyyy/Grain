import Foundation
import OSLog
import SwiftUI
#if canImport(MetricKit)
import MetricKit
#endif
#if os(iOS)
import UIKit
#endif

/// Журнал приложения: ключевые события — что запускалось, что не вышло.
/// Попадает в отчёт об ошибке, ничего лишнего наружу не уходит.
enum GrainLog {
    static let app = Logger(subsystem: "app.grain", category: "app")
    static let playback = Logger(subsystem: "app.grain", category: "playback")
    static let search = Logger(subsystem: "app.grain", category: "search")
    static let sync = Logger(subsystem: "app.grain", category: "sync")
}

/// Отчёты о падениях от системы.
///
/// iOS отдаёт их через MetricKit при следующем запуске после падения —
/// они складываются в папку приложения и попадают в отчёт об ошибке. На
/// Mac их можно прочитать и прямо из системной папки отчётов.
final class CrashCollector: NSObject, @unchecked Sendable {
    static let shared = CrashCollector()

    static var folder: URL {
        let url = AppFolder.root.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func start() {
        #if canImport(MetricKit)
        MXMetricManager.shared.add(self)
        #endif
    }
}

#if canImport(MetricKit)
extension CrashCollector: MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var crashed = false
        for payload in payloads where !(payload.crashDiagnostics ?? []).isEmpty || !(payload.hangDiagnostics ?? []).isEmpty {
            // Падения и зависания — разными именами: спрашивать об отчёте стоит только после падения.
            let crash = !(payload.crashDiagnostics ?? []).isEmpty
            crashed = crashed || crash
            let name = "\(crash ? "crash" : "hang")-\(Int(payload.timeStampEnd.timeIntervalSince1970)).json"
            try? payload.jsonRepresentation().write(to: Self.folder.appendingPathComponent(name))
        }
        if crashed { Task { @MainActor in CrashWatch.shared.check() } }
    }
}
#endif

/// Отчёт об ошибке одним текстовым файлом: устройство, настройки (без
/// ключей), журнал за последний час и отчёты о падениях.
@MainActor
enum BugReport {
    static func make(model: AppModel) async -> URL? {
        var text = "Отчёт Grain · \(Date().formatted(date: .abbreviated, time: .standard))\n\n"
        text += "## Устройство\n" + device() + "\n\n"
        text += "## Настройки\n" + settings(model) + "\n\n"
        text += "## Журнал за последний час\n" + (await Task.detached { log() }.value) + "\n\n"
        text += "## Падения\n" + crashes()

        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Grain-отчёт-\(stamp).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private static func device() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        var lines = ["Grain \(version)"]
        #if os(iOS)
        lines.append("\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)")
        #else
        lines.append("Mac · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        #endif
        lines.append("Модель: \(hardwareModel())")
        if let free = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage {
            lines.append("Свободно: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))")
        }
        lines.append("Язык: \(Locale.current.identifier)")
        return lines.joined(separator: "\n")
    }

    private static func hardwareModel() -> String {
        var size = 0
        let key = GPlatform.isMac ? "hw.model" : "hw.machine"
        sysctlbyname(key, nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(key, &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func settings(_ model: AppModel) -> String {
        let p = model.preferences
        var lines: [String] = []
        lines.append("Источники: \(model.sources.list.map { "\($0.kind.label)\($0.isEnabled ? "" : " (выкл.)")" }.joined(separator: ", "))")
        lines.append("Потолок размера: \(p.maxSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "нет")")
        lines.append("Экран телефона: \(p.compactScreen) · HDR избегать: \(p.avoidsHDR) · экранки: \(p.allowScreeners)")
        lines.append("Сотовая сеть: \(model.isOnCellular)")
        lines.append("Синхронизация: \(model.sync.isEnabled ? "включена" : "выключена")\(model.sync.lastError.map { " · ошибка: \($0)" } ?? "")")
        lines.append("Зрителей: \(model.profiles.count)")
        lines.append("История: \(model.history.entries.count) записей · загрузки: \(model.downloads.records.count)")
        if let request = model.player.request {
            lines.append("Играет: \(request.title) · \(model.player.video.isNative ? "системный плеер" : "VLC") · \(request.url.isFileURL ? "файл" : "поток")")
        }
        return lines.joined(separator: "\n")
    }

    /// Свои события и системные сообщения процесса за последний час —
    /// без чужих приложений: журнал читается только для Grain.
    nonisolated private static func log() -> String {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return "Журнал недоступен" }
        let since = store.position(date: Date().addingTimeInterval(-3600))
        guard let entries = try? store.getEntries(at: since) else { return "Журнал недоступен" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        var lines: [String] = []
        for case let entry as OSLogEntryLog in entries {
            // Свои события — все, системные — только ошибки и сбои.
            let own = entry.subsystem == "app.grain"
            guard own || entry.level == .error || entry.level == .fault else { continue }
            lines.append("\(formatter.string(from: entry.date)) [\(own ? entry.category : entry.subsystem)] \(entry.composedMessage)")
        }
        return lines.isEmpty ? "Пусто" : lines.suffix(600).joined(separator: "\n")
    }

    private static func crashes() -> String {
        var parts: [String] = []
        let manager = FileManager.default
        // Отчёты MetricKit (iPhone и Mac).
        let diagnostics = (try? manager.contentsOfDirectory(at: CrashCollector.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in diagnostics.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(3) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                parts.append("### \(url.lastPathComponent)\n" + String(text.prefix(20_000)))
            }
        }
        #if os(macOS)
        // На Mac — ещё и системные отчёты о падениях Grain.
        let reports = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports")
        let crashes = ((try? manager.contentsOfDirectory(at: reports, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Grain") && $0.pathExtension == "ips" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in crashes.prefix(2) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                parts.append("### \(url.lastPathComponent)\n" + String(text.prefix(30_000)))
            }
        }
        #endif
        return parts.isEmpty ? "Падений не было" : parts.joined(separator: "\n\n")
    }
}

/// Плашка в настройках: собрать отчёт и отправить его в Telegram-бот
/// поддержки одним нажатием — или поделиться файлом куда угодно.
struct BugReportRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var report: URL?
    @State private var building = false
    @State private var sending = false
    @State private var failed = false

    var body: some View {
        // Плашкой, а не строкой списка: вопрос, одна строка о том, что
        // внутри, и кнопки.
        VStack(alignment: .leading, spacing: GSpace.m) {
            HStack(alignment: .center, spacing: GSpace.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Отчёт об ошибке")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text("Сведения об устройстве, настройки без ключей и журнал за час.")
                        .font(.system(size: 13))
                        .foregroundStyle(GColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if report == nil {
                    GButton("Создать", variant: .secondary, size: .small, isLoading: building) {
                        building = true
                        Task {
                            report = await BugReport.make(model: model)
                            building = false
                        }
                    }
                }
            }
            if let report {
                HStack(spacing: GSpace.s) {
                    if TelegramSupport.canSendReports {
                        GButton(String(localized: "Отправить в Telegram"), symbol: "paperplane.fill", variant: .primary,
                                size: .small, isLoading: sending) { send(report) }
                    }
                    ShareLink(item: report) {
                        GButtonLabel(title: TelegramSupport.canSendReports ? nil : String(localized: "Отправить"),
                                     symbol: "square.and.arrow.up", size: .small)
                    }
                    .buttonStyle(GButtonStyle(variant: TelegramSupport.canSendReports ? .secondary : .primary,
                                              size: .small, iconOnly: TelegramSupport.canSendReports))
                    .accessibilityLabel("Поделиться файлом")
                }
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
            if failed {
                Label("Не удалось отправить. Поделитесь файлом.", systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(GColor.warning)
                    .transition(.opacity)
            }
        }
        .padding(GSpace.l)
        .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
        .animation(GMotion.snappy, value: report)
        .animation(GMotion.snappy, value: failed)
    }

    /// Отчёт уходит на сервер бота, а Telegram открывается сразу с ним:
    /// пользователю остаётся описать, что случилось.
    private func send(_ file: URL) {
        sending = true
        failed = false
        Task {
            defer { sending = false }
            do {
                openURL(try await TelegramSupport.upload(report: file))
            } catch {
                failed = true
            }
        }
    }
}

/// Плашка «Telegram»: помощь, источники и новости.
struct TelegramRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let link = TelegramSupport.link() {
            HStack(alignment: .center, spacing: GSpace.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Помощь в Telegram")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(GColor.textPrimary)
                    Text("Установка, источники и ответы на вопросы.")
                        .font(.system(size: 13))
                        .foregroundStyle(GColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                GButton("Открыть", variant: .secondary, size: .small) { openURL(link) }
            }
            .padding(GSpace.l)
            .background(GColor.raised, in: .rect(cornerRadius: 26, style: .continuous))
        }
    }
}
