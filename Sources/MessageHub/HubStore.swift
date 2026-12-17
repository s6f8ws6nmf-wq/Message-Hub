import Foundation
import AppKit
import UserNotifications

enum Pane: Hashable {
    case inbox, summary, whatsapp, messenger, telegram, activity, settings
}

/// Centrálny stav aplikácie: zbiera správy zo všetkých kanálov, počíta badge,
/// posiela notifikácie a riadi AI odpovede.
final class HubStore: ObservableObject {
    static let shared = HubStore()
    let settings = Settings.shared

    @Published var pane: Pane = .inbox
    /// Ľavý panel sa dá skryť (⌃⌘S alebo tlačidlo v schránke).
    @Published var sidebarVisible: Bool = UserDefaults.standard.object(forKey: "sidebarVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sidebarVisible, forKey: "sidebarVisible") }
    }
    /// Filter schránky: "all" alebo Channel.rawValue (vyberá sa v ľavom menu).
    @Published var channelFilter: String = "all"
    /// Poradie kanálov v ľavom menu (meniteľné ťahaním).
    @Published var channelOrder: [Channel] = {
        let saved = (UserDefaults.standard.array(forKey: "channelOrder") as? [String] ?? []).compactMap { Channel(rawValue: $0) }
        return saved + Channel.allCases.filter { !saved.contains($0) }
    }()

    func matchesFilter(_ c: Conversation) -> Bool {
        switch channelFilter {
        case "all": return true
        case "sms": return c.channel == .imessage && c.key.hasPrefix("SMS;")
        case "rcs": return c.channel == .imessage && c.key.hasPrefix("RCS;")
        default: return c.channel.rawValue == channelFilter
        }
    }

    var filterTitle: String {
        switch channelFilter {
        case "all": return "Všetky správy"
        case "sms": return "SMS"
        case "rcs": return "RCS"
        default: return Channel(rawValue: channelFilter)?.title ?? "Správy"
        }
    }

    func unreadSub(_ prefix: String) -> Int {
        return imessage.filter { $0.key.hasPrefix(prefix) && !isHidden($0) }.reduce(0) { $0 + $1.unread }
    }

    func moveChannels(visible: [Channel], from: IndexSet, to: Int) {
        var v = visible
        let moving = from.map { v[$0] }
        let insertAt = to - from.filter { $0 < to }.count
        for i in from.sorted(by: >) { v.remove(at: i) }
        v.insert(contentsOf: moving, at: max(0, min(insertAt, v.count)))
        channelOrder = v + channelOrder.filter { !v.contains($0) }
        UserDefaults.standard.set(channelOrder.map { $0.rawValue }, forKey: "channelOrder")
    }
    @Published var imessage: [Conversation] = []
    @Published var mail: [Conversation] = []
    @Published var webConvs: [Channel: [Conversation]] = [:]
    @Published var webTitleUnread: [Channel: Int] = [:]
    @Published var drafts: [Draft] = []
    @Published var activity: [ActivityItem] = []
    @Published var imessageError: String?
    @Published var mailError: String?
    @Published var summary: SummaryResult?
    @Published var summaryBusy = false
    @Published var summaryError: String?
    @Published var selectedID: String?
    /// Celé vlákno webového chatu (WhatsApp…) načítané po otvorení konverzácie
    @Published var fullThreads: [String: [ChatLine]] = [:]
    private var fullLoaded: [String: String] = [:]
    private var fullBusy = false

    func loadFull(_ c: Conversation) {
        guard c.channel.isWeb, !fullBusy, !working, let w = webChannels[c.channel] else { return }
        if CategoryStore.shared.isConcealed(c) { return }
        if fullLoaded[c.id] == c.lastKey { return }
        fullBusy = true
        w.openChat(name: c.target) { ok in
            if !ok { self.fullBusy = false; return }
            w.readThread { info in
                self.fullBusy = false
                self.fullLoaded[c.id] = c.lastKey
                if let info = info, !info.lines.isEmpty { self.fullThreads[c.id] = info.lines }
                if let list = self.webConvs[c.channel] { self.webConvs[c.channel] = list.map { self.applyFull($0) } }
                self.deepReadNext()
            }
        }
    }

    /// Ak už poznáme celé vlákno, zoznam ukáže skutočnú poslednú správu (celú, s odosielateľom).
    private func applyFull(_ c: Conversation) -> Conversation {
        guard fullLoaded[c.id] == c.lastKey, let lines = fullThreads[c.id], let last = lines.last, !last.fromMe || c.lastFromMe else { return c }
        var o = c
        o.lines = lines
        var t = last.text
        if t.isEmpty && !last.attachments.isEmpty { t = "📷 Fotka" }
        if c.isGroup, let s = last.sender, !s.isEmpty, !last.fromMe { t = s + ": " + t }
        o.lastText = t
        o.hasAttachments = lines.contains { !$0.attachments.isEmpty }
        return o
    }

    /// Na pozadí postupne prečíta celé nové správy z webových kanálov, aby ich bolo vidieť priamo v zozname.
    func deepReadNext() {
        guard Settings.shared.deepReadWeb, !fullBusy, !working else { return }
        let cats = CategoryStore.shared
        for ch in [Channel.whatsapp, .messenger, .telegram] {
            for c in webConvs[ch] ?? [] where c.unread > 0 && !c.lastFromMe && fullLoaded[c.id] != c.lastKey && !cats.isConcealed(c) {
                if deepTried[c.id] == c.lastKey { continue }
                deepTried[c.id] = c.lastKey
                loadFull(c)
                return
            }
        }
    }
    private var deepTried: [String: String] = [:]
    /// Stiahnuté prílohy e-mailov (id konverzácie -> súbory)
    @Published var mailAttachments: [String: [Attachment]] = [:]
    /// Skryté konverzácie: id -> podpis poslednej správy (po novej správe sa konverzácia vráti).
    @Published private(set) var hidden: [String: String] = (UserDefaults.standard.dictionary(forKey: "hiddenConvs") as? [String: String]) ?? [:]

    private let im = IMessageService()
    private let mailSvc = MailService()
    private(set) var webChannels: [Channel: WebChannel] = [:]

    private let appStart = Date()
    private var seen: [Channel: Set<String>] = [:]
    private var baselined = Set<Channel>()
    private var webDates: [String: Date] = [:]
    private var lastPreview: [String: String] = [:]
    private var handled = Set<String>()
    private var autoLog: [String: [Date]] = [:]
    private var queue: [Conversation] = []
    private var working = false
    private var lastIM = Date.distantPast
    private var lastMail = Date.distantPast
    private var lastContacts = Date()
    private var tickTimer: Timer?
    private var activityToken: NSObjectProtocol?

    private init() {}

    // MARK: - Odvodené hodnoty

    var all: [Conversation] {
        var list: [Conversation] = []
        if settings.isEnabled(.imessage) { list += imessage }
        if settings.isEnabled(.mail) { list += mail }
        for (ch, v) in webConvs where settings.isEnabled(ch) { list += v }
        return list.filter { !isHidden($0) }.sorted { $0.lastDate > $1.lastDate }
    }

    func unread(_ ch: Channel) -> Int {
        if !settings.isEnabled(ch) { return 0 }
        switch ch {
        case .imessage: return imessage.filter { !isHidden($0) }.reduce(0) { $0 + $1.unread }
        case .mail: return mail.filter { !isHidden($0) }.count
        case .whatsapp, .messenger, .telegram:
            let list = webConvs[ch] ?? []
            let s = list.filter { !isHidden($0) }.reduce(0) { $0 + $1.unread }
            let anyHidden = list.contains { isHidden($0) }
            return anyHidden ? s : max(s, webTitleUnread[ch] ?? 0)
        }
    }

    var totalUnread: Int { return Channel.allCases.reduce(0) { $0 + unread($1) } }

    // MARK: - Mazanie / skrývanie

    private func summarySig(_ c: Conversation) -> String { return c.lastKey + "|" + c.lastText }

    func isHidden(_ c: Conversation) -> Bool { return hidden[c.id] == summarySig(c) }

    /// Skryje konverzáciu z Hubu (v pôvodnej appke ostáva). Po novej správe sa objaví znova.
    func hide(_ c: Conversation) {
        hidden[c.id] = summarySig(c)
        UserDefaults.standard.set(hidden, forKey: "hiddenConvs")
        if selectedID == c.id { selectedID = nil }
        updateBadge()
    }

    func restoreHidden() {
        hidden = [:]
        UserDefaults.standard.set(hidden, forKey: "hiddenConvs")
        updateBadge()
    }

    /// E-mail z IMAP účtu sa zmaže aj na serveri, ostatné sa len skryjú.
    func deleteMail(_ c: Conversation) {
        guard c.key.hasPrefix("imap:") else { hide(c); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = ImapService.shared.delete(conv: c)
            DispatchQueue.main.async {
                switch r {
                case .success:
                    self.mail.removeAll { $0.id == c.id }
                    if self.selectedID == c.id { self.selectedID = nil }
                    self.updateBadge()
                case .failure(let e):
                    self.mailError = "Zmazanie zlyhalo: " + e.localizedDescription
                }
            }
        }
    }

    func updateBadge() {
        let n = totalUnread
        NSApp.dockTile.badgeLabel = n > 0 ? String(n) : ""
    }

    // MARK: - Štart

    func start() {
        // Nenechať macOS uspať aplikáciu (App Nap), aby kanály bežali aj na pozadí.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep], reason: "Message Hub beží na pozadí")
        ContactResolver.shared.reload()
        ContactResolver.requestAccess { [weak self] in self?.refreshIMessage() }
        Updater.shared.start()
        for ch in Channel.allCases where ch.isWeb && settings.isEnabled(ch) { _ = ensureWeb(ch) }
        refreshIMessage()
        lastIM = Date()
        if settings.isEnabled(.mail) { refreshMail(); lastMail = Date() }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let now = Date()
        if now.timeIntervalSince(lastIM) >= Double(max(5, settings.pollSeconds)) {
            lastIM = now
            refreshIMessage()
        }
        if now.timeIntervalSince(lastContacts) >= 600 {
            lastContacts = now
            ContactResolver.shared.reload()
        }
        if settings.isEnabled(.mail) && now.timeIntervalSince(lastMail) >= 90 {
            lastMail = now
            refreshMail()
        }
    }

    func refreshAll() {
        refreshIMessage()
        if settings.isEnabled(.mail) { refreshMail() }
        for (_, w) in webChannels { w.reload() }
    }

    @discardableResult
    func ensureWeb(_ ch: Channel) -> WebChannel {
        if let w = webChannels[ch] { return w }
        let w = WebChannel(channel: ch)
        w.onState = { [weak self] title, chats in self?.webState(ch, title: title, chats: chats) }
        w.onNotification = { [weak self] title, body in
            self?.notify(title: title, body: body, channel: ch)
        }
        webChannels[ch] = w
        w.load()
        return w
    }

    // MARK: - iMessage / Mail

    func refreshIMessage() {
        guard settings.isEnabled(.imessage) else { return }
        DispatchQueue.global(qos: .utility).async {
            let res = self.im.fetch()
            DispatchQueue.main.async {
                switch res {
                case .success(let convs):
                    self.imessageError = nil
                    self.imessage = convs
                    self.ingest(.imessage, convs)
                case .failure(let e):
                    self.imessageError = e.localizedDescription
                }
                self.updateBadge()
            }
        }
    }

    func refreshMail() {
        guard settings.isEnabled(.mail) else { return }
        let useApple = settings.appleMailEnabled
        let accounts = AccountStore.shared.accounts.filter { $0.enabled }
        DispatchQueue.global(qos: .utility).async {
            var all: [Conversation] = []
            var errors: [String] = []
            if useApple {
                switch self.mailSvc.fetch() {
                case .success(let c): all += c
                case .failure(let e): errors.append(e.localizedDescription)
                }
            }
            for acc in accounts {
                switch ImapService.shared.fetch(account: acc) {
                case .success(let c): all += c
                case .failure(let e): errors.append("\(acc.email): \(e.localizedDescription)")
                }
            }
            all.sort { $0.lastDate > $1.lastDate }
            DispatchQueue.main.async {
                self.mailError = errors.isEmpty ? nil : errors.joined(separator: "\n")
                self.mail = all
                self.ingest(.mail, all)
                self.updateBadge()
            }
        }
    }

    /// Porovná nový stav s predchádzajúcim; prvé načítanie je len „základ“ (nič sa neodpisuje).
    private func ingest(_ ch: Channel, _ convs: [Conversation]) {
        let known = seen[ch] ?? []
        var fresh: [Conversation] = []
        if baselined.contains(ch) {
            for c in convs where c.needsReply && !known.contains(c.lastKey) {
                // len naozaj nové správy (nie staré, čo sa „objavili“ v okne dotazu)
                if ch == .mail || c.lastDate > appStart.addingTimeInterval(-180) { fresh.append(c) }
            }
        }
        var merged = known
        for c in convs { merged.insert(c.lastKey) }
        seen[ch] = merged
        baselined.insert(ch)
        for c in fresh { handleIncoming(c) }
    }

    // MARK: - Webové kanály

    private func webState(_ ch: Channel, title: String, chats: [WebChat]) {
        // kým používateľ nie je prihlásený (QR kód / login), nie je čo spracovať
        if chats.isEmpty { return }

        var titleUnread = 0
        if let r = title.range(of: #"^\((\d+)\)"#, options: .regularExpression) {
            titleUnread = Int(title[r].dropFirst().dropLast()) ?? 0
        }
        webTitleUnread[ch] = titleUnread

        let isBase = !baselined.contains(ch)
        let known = seen[ch] ?? []
        var keys = Set<String>()
        var convs: [Conversation] = []
        var fresh: [Conversation] = []

        for c in chats where !c.name.isEmpty {
            let lk = "\(c.name)|\(c.preview)|\(c.fromMe ? 1 : 0)"
            keys.insert(lk)
            let changed = !isBase && !known.contains(lk)
            if changed && webDates[lk] == nil { webDates[lk] = Date() }
            let date = webDates[lk]
            let prev = lastPreview[ch.rawValue + c.name]
            lastPreview[ch.rawValue + c.name] = c.preview

            if c.unread == 0 && date == nil { continue }   // starý prečítaný chat – do schránky nepatrí

            // v skupine: „Meno: text“ → odosielateľ zvlášť
            var who: String? = nil
            var body = c.preview
            if c.group && !c.fromMe, let r = c.preview.range(of: ": ") {
                let n = String(c.preview[c.preview.startIndex..<r.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "~ "))
                if !n.isEmpty && n.count <= 40 { who = n; body = String(c.preview[r.upperBound...]) }
            }
            let conv = Conversation(channel: ch, key: c.name, title: ContactResolver.shared.displayName(c.name), isGroup: c.group,
                                    lastText: c.preview, lastDate: date ?? appStart, lastFromMe: c.fromMe,
                                    unread: c.unread,
                                    lines: [ChatLine(fromMe: c.fromMe, text: body, date: nil, sender: who)],
                                    target: c.name, subject: nil, lastKey: lk)
            convs.append(conv)

            // Nová prichádzajúca správa = zmenený náhľad + neprečítané + dnešný čas
            if changed && !c.fromMe && c.unread > 0 && c.recent && prev != c.preview {
                fresh.append(conv)
            }
        }

        var merged = known
        for k in keys { merged.insert(k) }
        if merged.count > 4000 { merged = keys }
        seen[ch] = merged
        baselined.insert(ch)
        webConvs[ch] = convs.map { applyFull($0) }
        deepReadNext()
        updateBadge()
        for c in fresh { handleIncoming(c) }
    }

    // MARK: - Notifikácie

    func notify(title: String, body: String, channel: Channel) {
        guard settings.notificationsEnabled, Bundle.main.bundleIdentifier != nil else { return }
        if NSApp.isActive && pane == paneFor(channel) { return }
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? channel.title : "\(channel.title) · \(title)"
        content.body = body
        content.sound = UNNotificationSound.default
        content.userInfo = ["channel": channel.rawValue]
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func paneFor(_ ch: Channel) -> Pane? {
        switch ch {
        case .whatsapp: return .whatsapp
        case .messenger: return .messenger
        case .telegram: return .telegram
        default: return nil
        }
    }

    /// Zapnúť / vypnúť zobrazovanie kanála (platí hneď, bez reštartu).
    func setEnabled(_ ch: Channel, _ on: Bool) {
        settings.setEnabled(ch, on)
        if on {
            switch ch {
            case .imessage: refreshIMessage()
            case .mail: refreshMail()
            default: _ = ensureWeb(ch)
            }
        } else {
            switch ch {
            case .imessage: imessage = []
            case .mail: mail = []
            default:
                webChannels[ch] = nil
                webConvs[ch] = []
                webTitleUnread[ch] = 0
            }
            seen[ch] = nil
            baselined.remove(ch)
            drafts.removeAll { $0.conv.channel == ch }
            if pane == paneFor(ch) { pane = .inbox }
        }
        updateBadge()
        objectWillChange.send()
    }

    /// Test e-mailu pre Nastavenia: koľko neprečítaných správ nájde, alebo čo zlyhalo.
    func testMail(completion: @escaping (String) -> Void) {
        if !settings.appleMailEnabled {
            completion("Apple Mail je vypnutý. E-mailové účty (IMAP) otestuješ tlačidlom „Test“ pri každom účte.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let res = self.mailSvc.fetch()
            DispatchQueue.main.async {
                switch res {
                case .success(let c):
                    completion("✅ Mail funguje. Neprečítaných správ v doručenej pošte: \(c.count).")
                case .failure(let e):
                    completion("❌ " + e.localizedDescription + " — Skontroluj, že v Mail.app máš nastavený účet a že je povolená Automatizácia (Nastavenia → Oprávnenia macOS).")
                }
            }
        }
    }

    func openChannelPane(_ raw: String) {
        switch raw {
        case Channel.whatsapp.rawValue: pane = .whatsapp
        case Channel.messenger.rawValue: pane = .messenger
        case Channel.telegram.rawValue: pane = .telegram
        default: pane = .inbox
        }
    }

    // MARK: - Nová prichádzajúca správa → notifikácia + AI

    private func handleIncoming(_ c: Conversation) {
        let k = c.id + "#" + c.lastKey
        if handled.contains(k) { return }
        handled.insert(k)
        if !c.channel.isWeb {
            if let cat = CategoryStore.shared.category(for: c), cat.locked {
                notify(title: "Súkromné · " + cat.lockedLabel(for: c.title), body: "Nová správa", channel: c.channel)
            } else {
                notify(title: (c.isGroup ? (c.lines.last?.sender.map { c.title + " · " + $0 } ?? c.title) : c.title),
                       body: (c.isGroup && c.lines.last?.sender != nil ? (c.lines.last?.text ?? c.lastText) : c.lastText), channel: c.channel)
            }
        }
        enqueueAuto(c)
    }

    func record(_ kind: ActivityKind, _ c: Conversation, _ text: String) {
        activity.insert(ActivityItem(kind: kind, channel: c.channel, title: c.title, text: text), at: 0)
        if activity.count > 300 { activity.removeLast(activity.count - 300) }
    }

    private func autoCount(_ id: String) -> Int {
        let cutoff = Date().addingTimeInterval(-3600)
        let list = (autoLog[id] ?? []).filter { $0 > cutoff }
        autoLog[id] = list
        return list.count
    }

    /// Režim AI odpovedí: kategória kontaktu má prednosť pred nastavením kanála.
    func replyMode(_ c: Conversation) -> AutoMode {
        return CategoryStore.shared.category(for: c)?.effectiveMode ?? settings.mode(c.channel)
    }

    private func enqueueAuto(_ c: Conversation) {
        let mode = replyMode(c)
        if mode == .off { return }
        if c.isGroup { record(.skipped, c, "Skupinový chat – preskočené."); return }
        if c.isBulk { record(.skipped, c, "Hromadný e-mail / newsletter – preskočené."); return }
        if c.channel == .mail {
            let t = c.target.lowercased()
            for w in ["noreply", "no-reply", "donotreply", "do-not-reply", "mailer-daemon", "notifications@", "newsletter"] where t.contains(w) {
                record(.skipped, c, "Automatický odosielateľ – preskočené.")
                return
            }
        }
        if !settings.isAllowed(title: c.title, key: c.key) {
            record(.skipped, c, "Kontakt nie je povolený v zozname (alebo je zablokovaný).")
            return
        }
        if mode == .auto && autoCount(c.id) >= settings.maxAutoPerHour {
            record(.skipped, c, "Dosiahnutý limit automatických odpovedí za hodinu.")
            return
        }
        queue.append(c)
        pump()
    }

    private func pump() {
        if working || queue.isEmpty { return }
        let c = queue.removeFirst()
        // Nerušiť používateľa, ktorý práve píše v tom istom webovom chate
        if c.channel.isWeb && NSApp.isActive && pane == paneFor(c.channel) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                self?.queue.append(c)
                self?.pump()
            }
            if queue.isEmpty { return }
            pump()
            return
        }
        working = true
        process(c) { [weak self] in
            self?.working = false
            self?.pump()
        }
    }

    private func gatherContext(_ c: Conversation, _ done: @escaping (Conversation?) -> Void) {
        guard c.channel.isWeb, let w = webChannels[c.channel] else { done(c); return }
        w.openChat(name: c.target) { ok in
            if !ok { done(c); return }   // zostane aspoň náhľad zo zoznamu
            w.readThread { info in
                guard let info = info, !info.lines.isEmpty else { done(c); return }
                if info.isGroup { self.record(.skipped, c, "Skupinový chat – preskočené."); done(nil); return }
                if info.lines.last?.fromMe == true { done(nil); return }
                var full = c
                full.lines = info.lines
                done(full)
            }
        }
    }

    private func process(_ c: Conversation, _ done: @escaping () -> Void) {
        gatherContext(c) { ctx in
            guard let conv = ctx else { done(); return }
            GroqClient.shared.decideReply(conv: conv, force: false) { res in
                DispatchQueue.main.async {
                    switch res {
                    case .failure(let e):
                        self.record(.error, conv, e.localizedDescription)
                        done()
                    case .success(let d):
                        if d.skip || d.reply.trimmed.isEmpty {
                            self.record(.skipped, conv, d.reason.isEmpty ? "AI usúdila, že odpoveď nie je potrebná." : d.reason)
                            done()
                            return
                        }
                        switch self.replyMode(conv) {
                        case .off:
                            done()
                        case .draft:
                            self.addDraft(conv, d.reply.trimmed)
                            done()
                        case .auto:
                            let delay = Double(self.settings.autoDelay) + Double.random(in: 0...5)
                            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                self.autoSend(conv, d.reply.trimmed, done)
                            }
                        }
                    }
                }
            }
        }
    }

    private func autoSend(_ conv: Conversation, _ text: String, _ done: @escaping () -> Void) {
        // Medzitým mohol používateľ odpísať sám
        if let cur = all.first(where: { $0.id == conv.id }), cur.lastFromMe, !conv.channel.isWeb {
            record(.skipped, conv, "Medzitým si odpísal(a) sám – neodosielam.")
            done()
            return
        }
        var out = text
        if settings.markAuto && !settings.autoSignature.trimmed.isEmpty {
            out += "\n\n" + settings.autoSignature.trimmed
        }
        send(conv, out, requireIncomingLast: true) { res in
            switch res {
            case .success:
                self.autoLog[conv.id, default: []].append(Date())
                self.record(.sent, conv, text)
            case .failure(let e):
                self.record(.error, conv, e.localizedDescription)
            }
            done()
        }
    }

    // MARK: - Odosielanie

    func send(_ conv: Conversation, _ text: String, requireIncomingLast: Bool,
              completion: @escaping (Result<Void, Error>) -> Void) {
        let finish: (Result<Void, Error>) -> Void = { res in
            DispatchQueue.main.async {
                completion(res)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refreshSoon(conv.channel) }
            }
        }
        switch conv.channel {
        case .imessage:
            DispatchQueue.global(qos: .userInitiated).async { finish(self.im.send(conv: conv, text: text)) }
        case .mail:
            DispatchQueue.global(qos: .userInitiated).async {
                if conv.key.hasPrefix("imap:") {
                    finish(ImapService.shared.reply(conv: conv, text: text))
                } else {
                    finish(self.mailSvc.reply(conv: conv, text: text))
                }
            }
        case .whatsapp, .messenger, .telegram:
            guard let w = webChannels[conv.channel] else {
                finish(.failure(HubError(message: "\(conv.channel.title) nie je zapnutý.")))
                return
            }
            w.sendMessage(to: conv.target, text: text, requireIncomingLast: requireIncomingLast, completion: finish)
        }
    }

    private func refreshSoon(_ ch: Channel) {
        switch ch {
        case .imessage: refreshIMessage()
        case .mail: refreshMail()
        default: break
        }
    }

    /// Ručné odoslanie z rozhrania.
    func sendManual(_ conv: Conversation, _ text: String, completion: @escaping (Result<Void, Error>) -> Void) {
        send(conv, text, requireIncomingLast: false) { res in
            if case .success = res { self.record(.sent, conv, text) }
            completion(res)
        }
    }

    // MARK: - Návrhy (drafty)

    func addDraft(_ conv: Conversation, _ text: String) {
        drafts.removeAll { $0.conv.id == conv.id }
        drafts.insert(Draft(conv: conv, text: text), at: 0)
        record(.draft, conv, text)
        notify(title: conv.title, body: "Návrh odpovede čaká na schválenie: " + text.clipped(80), channel: conv.channel)
    }

    func draft(for id: String) -> Draft? { return drafts.first { $0.conv.id == id } }

    func discardDraft(_ id: UUID) { drafts.removeAll { $0.id == id } }

    func sendDraft(_ d: Draft, text: String, completion: @escaping (Result<Void, Error>) -> Void) {
        send(d.conv, text, requireIncomingLast: false) { res in
            if case .success = res {
                self.record(.sent, d.conv, text)
                self.drafts.removeAll { $0.id == d.id }
            }
            completion(res)
        }
    }

    /// AI návrh odpovede na požiadanie (vždy vráti text).
    func suggest(_ conv: Conversation, completion: @escaping (Result<String, Error>) -> Void) {
        gatherContext(conv) { ctx in
            let c = ctx ?? conv
            GroqClient.shared.decideReply(conv: c, force: true) { res in
                DispatchQueue.main.async {
                    switch res {
                    case .failure(let e): completion(.failure(e))
                    case .success(let d): completion(.success(d.reply.trimmed))
                    }
                }
            }
        }
    }

    // MARK: - Súhrn

    /// Ignorované položky prehľadu: konverzácia → podpis poslednej správy. Vráti sa, keď príde nová správa.
    private var ignoredSummary: [String: String] {
        get { return (UserDefaults.standard.dictionary(forKey: "ignoredSummary") as? [String: String]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "ignoredSummary") }
    }

    func ignoreSummaryItem(_ item: SummaryItem) {
        if let c = all.first(where: { $0.id == item.convID }) {
            var m = ignoredSummary; m[c.id] = summarySig(c); ignoredSummary = m
        }
        if var s = summary {
            s.items.removeAll { $0.id == item.id }
            if s.items.isEmpty { s.overview = "Nič nečaká na tvoju odpoveď. 🎉" }
            summary = s
        }
    }

    func runSummary() {
        let cats = CategoryStore.shared
        let ign = ignoredSummary
        let list = Array(all.filter { c in
            guard c.needsReply else { return false }
            if let g = ign[c.id], g == summarySig(c) { return false }
            if let cat = cats.category(for: c) {
                if !cat.inSummary { return false }
                if cat.locked && cats.isConcealed(c) { return false }
            }
            return true
        }.prefix(40))
        if list.isEmpty {
            summary = SummaryResult(overview: "Nič nečaká na tvoju odpoveď. 🎉", items: [], date: Date())
            return
        }
        summaryBusy = true
        summaryError = nil
        GroqClient.shared.summarize(convs: list) { res in
            DispatchQueue.main.async {
                self.summaryBusy = false
                switch res {
                case .success(let s): self.summary = s
                case .failure(let e): self.summaryError = e.localizedDescription
                }
            }
        }
    }

    func open(_ convID: String) {
        selectedID = convID
        pane = .inbox
    }

    func useSuggestion(_ item: SummaryItem) {
        guard let conv = all.first(where: { $0.id == item.convID }) else { return }
        if !item.suggested.trimmed.isEmpty { addDraftSilently(conv, item.suggested.trimmed) }
        open(conv.id)
    }

    private func addDraftSilently(_ conv: Conversation, _ text: String) {
        drafts.removeAll { $0.conv.id == conv.id }
        drafts.insert(Draft(conv: conv, text: text), at: 0)
    }
}
