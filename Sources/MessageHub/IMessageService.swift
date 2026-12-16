import Foundation
import SQLite3
import Contacts

/// Mená z aplikácie Kontakty. Celá kniha sa načíta do pamäte a páruje sa podľa
/// posledných 9 číslic telefónu (takže +421900123456 = 0900 123 456) a e-mailu.
final class ContactResolver {
    static let shared = ContactResolver()
    private let store = CNContactStore()
    private var phones: [String: String] = [:]
    private var emails: [String: String] = [:]
    private let lock = NSLock()
    private var loading = false

    static func requestAccess(completion: @escaping () -> Void = {}) {
        CNContactStore().requestAccess(for: .contacts) { granted, _ in
            if granted { ContactResolver.shared.reload() }
            DispatchQueue.main.async { completion() }
        }
    }

    private static func phoneKey(_ s: String) -> String {
        let d = s.filter { $0.isNumber }
        return d.count > 9 ? String(d.suffix(9)) : d
    }

    /// Vyzerá reťazec ako telefónne číslo (a nie meno)?
    func looksLikeNumber(_ s: String) -> Bool {
        let t = s.trimmed
        if t.isEmpty || t.contains("@") { return false }
        let allowed = CharacterSet(charactersIn: "+0123456789 -()\u{00A0}")
        let digits = t.filter { $0.isNumber }.count
        return digits >= 7 && t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    func reload() {
        lock.lock()
        if loading { lock.unlock(); return }
        loading = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            defer { self.lock.lock(); self.loading = false; self.lock.unlock() }
            guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return }
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor
            ]
            var p: [String: String] = [:]
            var e: [String: String] = [:]
            let req = CNContactFetchRequest(keysToFetch: keys)
            try? self.store.enumerateContacts(with: req) { c, _ in
                var name = (c.givenName + " " + c.familyName).trimmed
                if name.isEmpty { name = c.nickname.trimmed }
                if name.isEmpty { name = c.organizationName.trimmed }
                if name.isEmpty { return }
                for ph in c.phoneNumbers {
                    let k = ContactResolver.phoneKey(ph.value.stringValue)
                    if k.count >= 6 { p[k] = name }
                }
                for em in c.emailAddresses { e[(em.value as String).lowercased()] = name }
            }
            self.lock.lock()
            self.phones = p
            self.emails = e
            self.lock.unlock()
        }
    }

    /// Meno z Kontaktov, inak pôvodný text (číslo / e-mail).
    func name(for handle: String) -> String {
        if handle.isEmpty { return "Neznámy" }
        lock.lock()
        defer { lock.unlock() }
        if handle.contains("@") { return emails[handle.lowercased()] ?? handle }
        let k = ContactResolver.phoneKey(handle)
        return phones[k] ?? handle
    }

    /// Pre názvy z webu: premení na meno len vtedy, ak vyzerajú ako číslo.
    func displayName(_ s: String) -> String {
        return looksLikeNumber(s) ? name(for: s) : s
    }
}

/// Číta iMessage z ~/Library/Messages/chat.db (vyžaduje „Plný prístup na disk“)
/// a odosiela cez Messages.app (AppleScript).
final class IMessageService {
    private let dbPath = NSHomeDirectory() + "/Library/Messages/chat.db"

    private struct Row {
        var rowid: Int64
        var text: String
        var date: Date
        var fromMe: Bool
        var read: Bool
        var handle: String
        var chatGuid: String
        var chatId: String
        var displayName: String
        var style: Int
    }

    private func col(_ s: OpaquePointer?, _ i: Int32) -> String {
        if let c = sqlite3_column_text(s, i) { return String(cString: c) }
        return ""
    }

    static let accessHint = "iMessage: nemám prístup k databáze Správ. Povoľ aplikácii „Plný prístup na disk“ (Systémové preferencie → Zabezpečenie a súkromie → Súkromie → Plný prístup na disk) a aplikáciu reštartuj."

    func fetch() -> Result<[Conversation], Error> {
        var db: OpaquePointer?
        if sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            sqlite3_close(db)
            return .failure(HubError(message: IMessageService.accessHint))
        }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, m.date, m.is_from_me, m.is_read,
               h.id, c.guid, c.chat_identifier, c.display_name, c.style
        FROM message m
        JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
        JOIN chat c ON c.ROWID = cmj.chat_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE m.date > ?1 AND m.item_type = 0 AND m.associated_message_type = 0
        ORDER BY m.date DESC
        LIMIT 900
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            let m = String(cString: sqlite3_errmsg(db))
            return .failure(HubError(message: "iMessage: \(m). \(IMessageService.accessHint)"))
        }
        defer { sqlite3_finalize(stmt) }

        // dátumy v chat.db: nanosekundy od 1. 1. 2001
        let since = (Date().timeIntervalSinceReferenceDate - 14 * 86400) * 1_000_000_000
        sqlite3_bind_int64(stmt, 1, Int64(since))

        var chats: [String: [Row]] = [:]
        var order: [String] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            var text = col(stmt, 1)
            if text.isEmpty, let blob = sqlite3_column_blob(stmt, 2) {
                let n = Int(sqlite3_column_bytes(stmt, 2))
                if n > 0 {
                    text = IMessageService.extract(Data(bytes: blob, count: n)) ?? ""
                }
            }
            text = text.replacingOccurrences(of: "\u{FFFC}", with: "[príloha]")
            if text.trimmed.isEmpty { text = "[príloha]" }

            let raw = Double(sqlite3_column_int64(stmt, 3))
            let secs = raw > 1_000_000_000_000 ? raw / 1_000_000_000 : raw
            let guid = col(stmt, 7)
            let row = Row(rowid: sqlite3_column_int64(stmt, 0),
                          text: text,
                          date: Date(timeIntervalSinceReferenceDate: secs),
                          fromMe: sqlite3_column_int(stmt, 4) == 1,
                          read: sqlite3_column_int(stmt, 5) == 1,
                          handle: col(stmt, 6),
                          chatGuid: guid,
                          chatId: col(stmt, 8),
                          displayName: col(stmt, 9),
                          style: Int(sqlite3_column_int(stmt, 10)))
            if chats[guid] == nil { order.append(guid) }
            chats[guid, default: []].append(row)
        }

        // prílohy k správam (obrázky, videá, súbory) – súbory sú v ~/Library/Messages/Attachments
        var atts: [Int64: [Attachment]] = [:]
        let ids = order.flatMap { (chats[$0] ?? []).prefix(14).map { String($0.rowid) } }
        if !ids.isEmpty {
            let asql = """
            SELECT maj.message_id, a.filename, a.mime_type, a.transfer_name
            FROM message_attachment_join maj JOIN attachment a ON a.ROWID = maj.attachment_id
            WHERE maj.message_id IN (\(ids.joined(separator: ",")))
            """
            var ast: OpaquePointer?
            if sqlite3_prepare_v2(db, asql, -1, &ast, nil) == SQLITE_OK {
                while sqlite3_step(ast) == SQLITE_ROW {
                    let path = (col(ast, 1) as NSString).expandingTildeInPath
                    if path.isEmpty { continue }
                    let name = col(ast, 3).isEmpty ? (path as NSString).lastPathComponent : col(ast, 3)
                    atts[sqlite3_column_int64(ast, 0), default: []].append(Attachment(name: name, path: path, mime: col(ast, 2)))
                }
                sqlite3_finalize(ast)
            }
        }

        var result: [Conversation] = []
        for guid in order {
            guard let rowsDesc = chats[guid], let newest = rowsDesc.first else { continue }
            let rows = Array(rowsDesc.reversed().suffix(14))
            let isGroup = newest.style == 43
            let title: String
            if !newest.displayName.isEmpty {
                title = newest.displayName
            } else if isGroup {
                title = "Skupinový chat"
            } else {
                title = ContactResolver.shared.name(for: newest.chatId)
            }
            let lines = rows.map { r -> ChatLine in
                let sender: String? = (r.fromMe || r.handle.isEmpty) ? nil : ContactResolver.shared.name(for: r.handle)
                let a = atts[r.rowid] ?? []
                var text = r.text
                if !a.isEmpty {
                    text = text.replacingOccurrences(of: "[príloha]", with: "").trimmed
                }
                return ChatLine(fromMe: r.fromMe, text: text, date: r.date, sender: sender, attachments: a)
            }
            let unread = rowsDesc.filter { !$0.fromMe && !$0.read }.count
            var conv = Conversation(channel: .imessage, key: guid, title: title, isGroup: isGroup,
                                    lastText: newest.text, lastDate: newest.date, lastFromMe: newest.fromMe,
                                    unread: unread, lines: lines, target: guid, subject: nil,
                                    lastKey: String(newest.rowid))
            conv.fallbackHandle = newest.chatId
            result.append(conv)
        }
        return .success(result)
    }

    /// Text z `attributedBody` (typedstream), keď je stĺpec `text` prázdny.
    static func extract(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = Array("NSString".utf8)
        guard bytes.count > marker.count + 8 else { return nil }
        var start = -1
        var i = 0
        while i <= bytes.count - marker.count {
            if bytes[i] == marker[0] && Array(bytes[i..<(i + marker.count)]) == marker { start = i + marker.count; break }
            i += 1
        }
        guard start >= 0 else { return nil }
        var p = start + 5
        guard p < bytes.count else { return nil }
        var len = 0
        if bytes[p] == 0x81 {
            guard p + 2 < bytes.count else { return nil }
            len = Int(bytes[p + 1]) | (Int(bytes[p + 2]) << 8)
            p += 3
        } else {
            len = Int(bytes[p])
            p += 1
        }
        guard len > 0, p + len <= bytes.count else { return nil }
        return String(bytes: bytes[p..<(p + len)], encoding: .utf8)
    }

    // MARK: - Odoslanie

    func send(conv: Conversation, text: String) -> Result<Void, Error> {
        let script = """
        on run argv
            set theTarget to item 1 of argv
            set theText to item 2 of argv
            set theHandle to item 3 of argv
            tell application "Messages"
                try
                    send theText to chat id theTarget
                on error errMsg number errNum
                    try
                        set theService to 1st service whose service type = iMessage
                        send theText to buddy theHandle of theService
                    on error
                        set theService to 1st service whose service type = SMS
                        send theText to buddy theHandle of theService
                    end try
                end try
            end tell
        end run
        """
        switch AppleScript.run(script, args: [conv.target, text, conv.fallbackHandle]) {
        case .success: return .success(())
        case .failure(let e): return .failure(HubError(message: "iMessage: \(e.localizedDescription)"))
        }
    }
}
