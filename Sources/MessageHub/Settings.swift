import Foundation
import AppKit
import SwiftUI

enum AutoMode: String, CaseIterable, Identifiable {
    case off, draft, auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Vypnuté"
        case .draft: return "Navrhnúť (schvaľujem ja)"
        case .auto: return "Odpovedať automaticky"
        }
    }
}

final class Settings: ObservableObject {
    static let shared = Settings()

    static func applyAppearance(_ mode: String) {
        switch mode {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    static let defaultTemplate = """
    Odpovedáš za mňa na správy. Píš v mojom mene (prvá osoba), prirodzene, priateľsky a stručne (1–3 vety).
    Odpovedaj v tom istom jazyku, v akom mi správa prišla (predvolene po slovensky).
    Ak sa niekto pýta, či mám čas alebo dokedy niečo stihnem, nič nesľubuj – napíš, že sa mu ozvem neskôr.
    Pri pracovných veciach buď slušný a vecný, pri kamarátoch uvoľnený.
    """

    private let d = UserDefaults.standard

    /// Groq kľúč je v Kľúčenke macOS (nie v nastaveniach, nie v kóde).
    @Published var groqKey: String { didSet { Keychain.set(groqKey, for: "groqAPIKey") } }
    @Published var model: String { didSet { d.set(model, forKey: "model") } }
    /// OpenAI-kompatibilné API (Groq, OpenAI, OpenRouter, vlastné).
    @Published var aiBaseURL: String { didSet { d.set(aiBaseURL, forKey: "aiBaseURL") } }
    @Published var template: String { didSet { d.set(template, forKey: "template") } }
    @Published var allowList: String { didSet { d.set(allowList, forKey: "allowList") } }
    @Published var blockList: String { didSet { d.set(blockList, forKey: "blockList") } }
    @Published var markAuto: Bool { didSet { d.set(markAuto, forKey: "markAuto") } }
    @Published var autoSignature: String { didSet { d.set(autoSignature, forKey: "autoSignature") } }
    @Published var autoDelay: Int { didSet { d.set(autoDelay, forKey: "autoDelay") } }
    @Published var maxAutoPerHour: Int { didSet { d.set(maxAutoPerHour, forKey: "maxAutoPerHour") } }
    @Published var pollSeconds: Int { didSet { d.set(pollSeconds, forKey: "pollSeconds") } }
    @Published var whatsappEnabled: Bool { didSet { d.set(whatsappEnabled, forKey: "whatsappEnabled") } }
    @Published var messengerEnabled: Bool { didSet { d.set(messengerEnabled, forKey: "messengerEnabled") } }
    @Published var appleMailEnabled: Bool { didSet { d.set(appleMailEnabled, forKey: "appleMailEnabled") } }
    @Published var telegramEnabled: Bool { didSet { d.set(telegramEnabled, forKey: "telegramEnabled") } }
    @Published var imessageEnabled: Bool { didSet { d.set(imessageEnabled, forKey: "imessageEnabled") } }
    @Published var mailEnabled: Bool { didSet { d.set(mailEnabled, forKey: "mailEnabled") } }
    /// Vzhľad appky: "system" / "light" / "dark"
    /// Farba neprečítaných správ: "channel" (podľa kanála) alebo názov farby
    @Published var unreadColorName: String { didSet { d.set(unreadColorName, forKey: "unreadColorName") } }
    func unreadColor(for ch: Channel) -> Color {
        switch unreadColorName {
        case "blue": return .blue
        case "red": return .red
        case "orange": return .orange
        case "green": return .green
        case "purple": return .purple
        case "pink": return .pink
        case "teal": return Color(NSColor.systemTeal)
        default: return ch.color
        }
    }
    /// Na pozadí otvárať nové webové chaty a čítať celé správy (označí ich v apke ako prečítané)
    @Published var deepReadWeb: Bool { didSet { d.set(deepReadWeb, forKey: "deepReadWeb") } }
    @Published var appearance: String { didSet { d.set(appearance, forKey: "appearance"); Settings.applyAppearance(appearance) } }
    @Published var notificationsEnabled: Bool { didSet { d.set(notificationsEnabled, forKey: "notificationsEnabled") } }
    @Published var autoInstallUpdates: Bool { didSet { d.set(autoInstallUpdates, forKey: "autoInstallUpdates") } }
    @Published var modes: [String: String] { didSet { d.set(modes, forKey: "modes") } }

    private init() {
        let d = UserDefaults.standard
        var savedKey = Keychain.get("groqAPIKey") ?? ""
        if savedKey.trimmed.isEmpty, let old = d.string(forKey: "groqKey"), !old.trimmed.isEmpty {
            savedKey = old                          // presun zo starej verzie
            Keychain.set(old, for: "groqAPIKey")
        }
        d.removeObject(forKey: "groqKey")
        groqKey = savedKey.trimmed.isEmpty ? Config.groqAPIKey : savedKey
        model = d.string(forKey: "model") ?? Config.defaultModel
        aiBaseURL = d.string(forKey: "aiBaseURL") ?? "https://api.groq.com/openai/v1"
        template = d.string(forKey: "template") ?? Settings.defaultTemplate
        allowList = d.string(forKey: "allowList") ?? ""
        blockList = d.string(forKey: "blockList") ?? ""
        markAuto = d.object(forKey: "markAuto") as? Bool ?? true
        autoSignature = d.string(forKey: "autoSignature") ?? "🤖 (automatická odpoveď)"
        autoDelay = d.object(forKey: "autoDelay") as? Int ?? 15
        maxAutoPerHour = d.object(forKey: "maxAutoPerHour") as? Int ?? 3
        pollSeconds = d.object(forKey: "pollSeconds") as? Int ?? 10
        whatsappEnabled = d.object(forKey: "whatsappEnabled") as? Bool ?? true
        messengerEnabled = d.object(forKey: "messengerEnabled") as? Bool ?? true
        mailEnabled = d.object(forKey: "mailEnabled") as? Bool ?? true
        appleMailEnabled = d.object(forKey: "appleMailEnabled") as? Bool ?? false
        telegramEnabled = d.object(forKey: "telegramEnabled") as? Bool ?? true
        imessageEnabled = d.object(forKey: "imessageEnabled") as? Bool ?? true
        appearance = d.string(forKey: "appearance") ?? "system"
        deepReadWeb = d.object(forKey: "deepReadWeb") as? Bool ?? true
        unreadColorName = d.string(forKey: "unreadColorName") ?? "channel"
        notificationsEnabled = d.object(forKey: "notificationsEnabled") as? Bool ?? true
        autoInstallUpdates = d.object(forKey: "autoInstallUpdates") as? Bool ?? true
        modes = d.dictionary(forKey: "modes") as? [String: String] ?? [:]
    }

    func isEnabled(_ c: Channel) -> Bool {
        switch c {
        case .imessage: return imessageEnabled
        case .whatsapp: return whatsappEnabled
        case .messenger: return messengerEnabled
        case .telegram: return telegramEnabled
        case .mail: return mailEnabled
        }
    }

    func setEnabled(_ c: Channel, _ v: Bool) {
        switch c {
        case .imessage: imessageEnabled = v
        case .whatsapp: whatsappEnabled = v
        case .messenger: messengerEnabled = v
        case .telegram: telegramEnabled = v
        case .mail: mailEnabled = v
        }
    }

    func mode(_ c: Channel) -> AutoMode {
        return AutoMode(rawValue: modes[c.rawValue] ?? "draft") ?? .draft
    }

    func setMode(_ m: AutoMode, for c: Channel) {
        modes[c.rawValue] = m.rawValue
    }

    private func items(_ s: String) -> [String] {
        return s.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: ",\n;"))
            .map { $0.trimmed }
            .filter { !$0.isEmpty }
    }

    /// Whitelist / blacklist podľa mena alebo identifikátora (obsahuje podreťazec).
    func isAllowed(title: String, key: String) -> Bool {
        let hay = (title + " " + key).lowercased()
        for b in items(blockList) where hay.contains(b) { return false }
        let allow = items(allowList)
        if allow.isEmpty { return true }
        for a in allow where hay.contains(a) { return true }
        return false
    }
}
