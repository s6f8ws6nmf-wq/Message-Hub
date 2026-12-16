import Foundation

/// Zlučovanie konverzácií podľa kontaktu: rovnaký človek na WhatsAppe, v maili, iMessage… = jedno vlákno.
/// Automaticky podľa mena (z Kontaktov), ručne cez prepojenia („alias → meno“).
final class ContactLinks: ObservableObject {
    static let shared = ContactLinks()

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "mergeThreads") } }
    /// alias (meno malými písmenami) -> zobrazované meno kontaktu
    @Published var links: [String: String] { didSet { UserDefaults.standard.set(links, forKey: "contactLinks") } }

    private init() {
        enabled = UserDefaults.standard.object(forKey: "mergeThreads") as? Bool ?? false
        links = (UserDefaults.standard.dictionary(forKey: "contactLinks") as? [String: String]) ?? [:]
    }

    func alias(_ c: Conversation) -> String { return c.title.trimmed.lowercased() }

    func canonical(_ c: Conversation) -> String {
        var name = c.title.trimmed
        var hops = 0
        while let next = links[name.lowercased()], next.lowercased() != name.lowercased(), hops < 5 {
            name = next
            hops += 1
        }
        return name
    }

    func isLinked(_ c: Conversation) -> Bool { return links[alias(c)] != nil }

    func link(_ c: Conversation, to name: String) {
        guard name.lowercased() != alias(c) else { return }
        links[alias(c)] = name
        HubStore.shared.objectWillChange.send()
    }

    func unlink(_ aliasKey: String) {
        links[aliasKey] = nil
        HubStore.shared.objectWillChange.send()
    }
}

struct ContactThread: Identifiable {
    let id: String
    let name: String
    let convs: [Conversation]       // najnovšia prvá

    var latest: Conversation { return convs[0] }
    var unread: Int { return convs.reduce(0) { $0 + $1.unread } }
    var channels: [Channel] {
        var out: [Channel] = []
        for c in convs where !out.contains(c.channel) { out.append(c.channel) }
        return out
    }

    /// Zoskupí konverzácie podľa kontaktu. Skupinové chaty ostávajú samostatné.
    static func group(_ list: [Conversation]) -> [ContactThread] {
        let links = ContactLinks.shared
        var order: [String] = []
        var map: [String: [Conversation]] = [:]
        var names: [String: String] = [:]
        for c in list {
            let key = c.isGroup ? "g:" + c.id : links.canonical(c).lowercased()
            if map[key] == nil { order.append(key); names[key] = c.isGroup ? c.title : links.canonical(c) }
            map[key, default: []].append(c)
        }
        return order.map { k in
            ContactThread(id: "thread:" + k, name: names[k] ?? k,
                          convs: (map[k] ?? []).sorted { $0.lastDate > $1.lastDate })
        }.sorted { $0.latest.lastDate > $1.latest.lastDate }
    }
}
