import SwiftUI
import AppKit
import LocalAuthentication

/// Kategória kontaktov (Pracovné, Osobné, Rodina…) s vlastnými pravidlami.
struct ContactCategory: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var colorName: String
    /// Inkognito: meno a text sú skryté, kým appku neodomkneš (Touch ID / heslo Macu).
    var locked: Bool
    /// Zahrnúť do AI prehľadu „komu mám odpovedať“.
    var inSummary: Bool
    /// "inherit" = podľa kanála, inak AutoMode.rawValue (off/draft/auto).
    var replyMode: String
    /// Extra pokyny pre AI pri odpovediach tejto kategórii (napr. „vykaj, formálne“).
    var aiNote: String
    /// Čo ukázať pri zamknutej konverzácii: "none" / "initials" / "name" (nil = iniciály).
    var lockedShow: String?

    /// Označenie odosielateľa, keď je konverzácia zamknutá.
    func lockedLabel(for title: String) -> String {
        switch lockedShow ?? "initials" {
        case "name": return title
        case "none": return name
        default:
            let parts = title.split(separator: " ").prefix(2)
            let ini = parts.compactMap { $0.first }.map { String($0).uppercased() + "." }.joined(separator: " ")
            return ini.isEmpty ? name : ini
        }
    }

    static let colors: [(String, String)] = [
        ("blue", "Modrá"), ("green", "Zelená"), ("orange", "Oranžová"), ("red", "Červená"),
        ("purple", "Fialová"), ("pink", "Ružová"), ("gray", "Sivá")
    ]

    var color: Color {
        switch colorName {
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        case "purple": return .purple
        case "pink": return .pink
        case "gray": return .gray
        default: return .blue
        }
    }

    var effectiveMode: AutoMode? {
        return replyMode == "inherit" ? nil : AutoMode(rawValue: replyMode)
    }
}

final class CategoryStore: ObservableObject {
    static let shared = CategoryStore()

    @Published var categories: [ContactCategory] { didSet { save() } }
    /// kľúč kontaktu (meno malými písmenami) -> id kategórie
    @Published var assignments: [String: String] { didSet { save() } }
    @Published private(set) var unlocked = false

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "categories"),
           let list = try? JSONDecoder().decode([ContactCategory].self, from: data) {
            categories = list
        } else {
            categories = [
                ContactCategory(id: "work", name: "Pracovné", colorName: "blue", locked: false, inSummary: true,
                                replyMode: "inherit", aiNote: "Píš profesionálne a vecne."),
                ContactCategory(id: "personal", name: "Osobné", colorName: "green", locked: false, inSummary: true,
                                replyMode: "inherit", aiNote: "Píš priateľsky a neformálne."),
                ContactCategory(id: "private", name: "Súkromné", colorName: "purple", locked: true, inSummary: false,
                                replyMode: "off", aiNote: "")
            ]
        }
        assignments = (d.dictionary(forKey: "categoryAssignments") as? [String: String]) ?? [:]
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.lock()
        }
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(categories) { d.set(data, forKey: "categories") }
        d.set(assignments, forKey: "categoryAssignments")
    }

    /// Kontakt sa páruje podľa mena – rovnaký človek tak má kategóriu na všetkých kanáloch.
    func personKey(_ c: Conversation) -> String {
        return ContactLinks.shared.canonical(c).trimmed.lowercased()
    }

    func category(for c: Conversation) -> ContactCategory? {
        guard let id = assignments[personKey(c)] else { return nil }
        return categories.first { $0.id == id }
    }

    func assign(_ c: Conversation, to catID: String?) {
        assignments[personKey(c)] = catID
        HubStore.shared.objectWillChange.send()
    }

    /// Je konverzácia v uzamknutej kategórii a appka zamknutá?
    func isConcealed(_ c: Conversation) -> Bool {
        return !unlocked && (category(for: c)?.locked ?? false)
    }

    var hasLockedCategory: Bool { return categories.contains { $0.locked } }

    func unlock() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            unlocked = true   // Mac bez hesla – nie je čím overiť
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "odomknúť súkromné konverzácie") { ok, _ in
            DispatchQueue.main.async {
                if ok {
                    self.unlocked = true
                    HubStore.shared.objectWillChange.send()
                }
            }
        }
    }

    func lock() {
        if unlocked {
            unlocked = false
            HubStore.shared.objectWillChange.send()
        }
    }

    func addCategory() {
        categories.append(ContactCategory(id: UUID().uuidString, name: "Nová kategória", colorName: "orange",
                                          locked: false, inSummary: true, replyMode: "inherit", aiNote: ""))
    }

    func remove(_ id: String) {
        categories.removeAll { $0.id == id }
        assignments = assignments.filter { $0.value != id }
    }
}

// MARK: - UI

/// Výber kategórie v hlavičke konverzácie.
struct CategoryMenu: View {
    let conv: Conversation
    @ObservedObject var cats = CategoryStore.shared

    var body: some View {
        let current = cats.category(for: conv)
        return Menu {
            Button("Bez kategórie") { cats.assign(conv, to: nil) }
            ForEach(cats.categories) { cat in
                Button(cat.name + (cat.locked ? " (zamknuté)" : "")) { cats.assign(conv, to: cat.id) }
            }
        } label: {
            Text(current?.name ?? "Kategória")
        }
        .frame(width: 130)
    }
}

/// Zobrazí sa namiesto obsahu uzamknutej konverzácie.
struct LockedView: View {
    let category: String
    @ObservedObject var cats = CategoryStore.shared

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 40)).foregroundColor(.secondary)
            Text("Súkromná konverzácia (\(category))").font(.headline)
            Text("Obsah je skrytý. Odomkni ho Touch ID alebo heslom Macu.").foregroundColor(.secondary)
            Button("Odomknúť") { cats.unlock() }
            Spacer()
        }.frame(maxWidth: .infinity)
    }
}

struct CategoriesBox: View {
    @ObservedObject var cats = CategoryStore.shared

    var body: some View {
        GroupBox(label: Text("Kategórie kontaktov").font(.headline)) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Kontakt zaradíš v hlavičke konverzácie (tlačidlo „Kategória“). Platí pre všetky kanály s rovnakým menom.")
                    .font(.caption).foregroundColor(.secondary)
                ForEach(cats.categories) { cat in
                    CategoryEditor(cat: cat)
                    Divider()
                }
                Button("Pridať kategóriu") { cats.addCategory() }
            }.padding(6)
        }
    }
}

struct CategoryEditor: View {
    let cat: ContactCategory
    @ObservedObject var cats = CategoryStore.shared

    private func binding<T>(_ kp: WritableKeyPath<ContactCategory, T>) -> Binding<T> {
        return Binding(get: {
            (self.cats.categories.first { $0.id == self.cat.id } ?? self.cat)[keyPath: kp]
        }, set: { v in
            if let i = self.cats.categories.firstIndex(where: { $0.id == self.cat.id }) {
                self.cats.categories[i][keyPath: kp] = v
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(cat.color).frame(width: 12, height: 12)
                TextField("Názov", text: binding(\.name)).frame(width: 160)
                Picker("", selection: binding(\.colorName)) {
                    ForEach(ContactCategory.colors, id: \.0) { c in Text(c.1).tag(c.0) }
                }.labelsHidden().frame(width: 110)
                Spacer()
                Button("Odstrániť") { cats.remove(cat.id) }
            }
            HStack {
                Toggle("Inkognito (zamknuté)", isOn: binding(\.locked))
                Toggle("Zahrnúť do AI prehľadu", isOn: binding(\.inSummary))
            }
            Picker("AI odpovede", selection: binding(\.replyMode)) {
                Text("Podľa nastavenia kanála").tag("inherit")
                ForEach(AutoMode.allCases) { m in Text(m.title).tag(m.rawValue) }
            }.frame(width: 380)
            TextField("Pokyny pre AI pre túto kategóriu (napr. vykaj, formálne)", text: binding(\.aiNote))
            if cat.locked {
                Picker("Keď je zamknuté, zobraziť", selection: Binding(get: { cat.lockedShow ?? "initials" },
                                                                       set: { v in
                    if let i = cats.categories.firstIndex(where: { $0.id == cat.id }) { cats.categories[i].lockedShow = v }
                })) {
                    Text("Iniciály odosielateľa (napr. J. N.)").tag("initials")
                    Text("Celé meno odosielateľa").tag("name")
                    Text("Nič, len názov kategórie").tag("none")
                }.frame(width: 420)
                Text("Text správy ostáva skrytý, kým appku neodomkneš.").font(.caption).foregroundColor(.secondary)
            }
        }
    }
}
