import Foundation

/// IMAP/SMTP cez systémový `curl` (súčasť macOS): šifrované spojenie, STARTTLS aj prihlásenie rieši curl.
/// Heslo sa curlu posiela cez stdin (nie v argumentoch), takže nie je vidieť v zozname procesov.
final class ImapService {
    static let shared = ImapService()

    private var cache: [String: Conversation] = [:]
    private let lock = NSLock()

    // MARK: - curl

    private func esc(_ s: String) -> String {
        return s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func friendly(_ stderr: String) -> String {
        let t = stderr.trimmed
        if t.contains("(67)") || t.contains("(9)") || t.lowercased().contains("login") || t.contains("AUTHENTICATIONFAILED") {
            return "Prihlásenie zlyhalo – skontroluj meno a heslo (pri Gmaile/iCloud/Yahoo treba heslo aplikácie)."
        }
        if t.contains("(6)") { return "Server sa nenašiel – skontroluj adresu servera." }
        if t.contains("(7)") { return "Nepodarilo sa pripojiť – skontroluj adresu a port servera." }
        if t.contains("(28)") { return "Server neodpovedal včas." }
        if t.contains("(35)") || t.contains("(60)") || t.contains("(58)") { return "Chyba šifrovaného spojenia (TLS) – skontroluj port (993 / 465 / 587)." }
        return t.isEmpty ? "Neznáma chyba spojenia." : t
    }

    private func runCurl(_ args: [String], user: String, pass: String) -> Result<Data, Error> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-s", "-S", "--max-time", "45", "-K", "-"] + args
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        do { try p.run() } catch { return .failure(error) }
        let cfg = "user = \"\(esc(user)):\(esc(pass))\"\n"
        inPipe.fileHandleForWriting.write(cfg.data(using: .utf8) ?? Data())
        inPipe.fileHandleForWriting.closeFile()
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            return .failure(HubError(message: friendly(String(data: err, encoding: .utf8) ?? "")))
        }
        return .success(out)
    }

    private func imapURL(_ a: MailAccount) -> (String, [String]) {
        if a.imapPort == 143 { return ("imap://\(a.imapHost):143/INBOX", ["--ssl-reqd"]) }
        return ("imaps://\(a.imapHost):\(a.imapPort)/INBOX", [])
    }

    private func smtpURL(_ a: MailAccount) -> (String, [String]) {
        if a.smtpPort == 465 { return ("smtps://\(a.smtpHost):465", []) }
        return ("smtp://\(a.smtpHost):\(a.smtpPort)", ["--ssl-reqd"])
    }

    // MARK: - Načítanie

    private func searchUnseen(_ a: MailAccount, password: String) -> Result<[Int], Error> {
        let (url, extra) = imapURL(a)
        switch runCurl([url, "-X", "UID SEARCH UNSEEN"] + extra, user: a.username, pass: password) {
        case .failure(let e): return .failure(e)
        case .success(let data):
            let text = String(data: data, encoding: .utf8) ?? ""
            var uids: [Int] = []
            for line in text.components(separatedBy: .newlines) where line.hasPrefix("* SEARCH") {
                for part in line.split(separator: " ") { if let n = Int(part) { uids.append(n) } }
            }
            return .success(uids)
        }
    }

    func test(account a: MailAccount, password: String) -> Result<Int, Error> {
        switch searchUnseen(a, password: password) {
        case .success(let u): return .success(u.count)
        case .failure(let e): return .failure(e)
        }
    }

    func fetch(account a: MailAccount) -> Result<[Conversation], Error> {
        guard let pw = Keychain.get(a.id), !pw.isEmpty else {
            return .failure(HubError(message: "Chýba heslo (pridaj účet znova)."))
        }
        let uids: [Int]
        switch searchUnseen(a, password: pw) {
        case .failure(let e): return .failure(e)
        case .success(let u): uids = Array(u.suffix(15))
        }

        var result: [Conversation] = []
        var keep = Set<String>()
        for uid in uids.reversed() {
            let key = "imap:\(a.id):\(uid)"
            keep.insert(key)
            lock.lock()
            let cached = cache[key]
            lock.unlock()
            if let c = cached { result.append(c); continue }
            if let c = fetchOne(a, uid: uid, key: key, password: pw) {
                lock.lock(); cache[key] = c; lock.unlock()
                result.append(c)
            }
        }
        // zabudnúť správy, ktoré už nie sú neprečítané
        lock.lock()
        for k in cache.keys where k.hasPrefix("imap:\(a.id):") && !keep.contains(k) { cache[k] = nil }
        lock.unlock()
        return .success(result)
    }

    private func fetchOne(_ a: MailAccount, uid: Int, key: String, password: String) -> Conversation? {
        let (url, extra) = imapURL(a)
        let cmd = "UID FETCH \(uid) (BODY.PEEK[HEADER] BODY.PEEK[TEXT]<0.8000>)"
        guard case .success(let data) = runCurl([url, "-X", cmd] + extra, user: a.username, pass: password) else { return nil }
        let parts = ImapService.literals(data)
        guard let headerData = parts.first else { return nil }
        let textData = parts.count > 1 ? parts[1] : Data()
        let m = MimeParser.parse(header: headerData, text: textData)

        let (rawName, addr) = MailService.splitSender(m.from)
        let replyAddr = m.replyTo.isEmpty ? addr : MailService.splitSender(m.replyTo).1
        let resolved = ContactResolver.shared.name(for: addr)
        let name = resolved == addr ? (rawName.isEmpty ? addr : rawName) : resolved
        let date = m.date ?? Date()
        let line = ChatLine(fromMe: false, text: m.body, date: date, sender: name)
        var conv = Conversation(channel: .mail, key: key, title: name, isGroup: false,
                                lastText: m.subject + " — " + m.body.replacingOccurrences(of: "\n", with: " ").clipped(160),
                                lastDate: date, lastFromMe: false, unread: 1,
                                lines: [line], target: replyAddr, subject: m.subject, lastKey: key)
        conv.fallbackHandle = m.messageID
        conv.accountLabel = a.email
        conv.isBulk = m.bulk
        conv.hasAttachments = m.hasAttachments
        return conv
    }

    /// Vytiahne `{n}\r\n<n bajtov>` bloky (literály) z odpovede servera.
    static func literals(_ d: Data) -> [Data] {
        let b = [UInt8](d)
        var res: [Data] = []
        var i = 0
        while i < b.count {
            if b[i] == 123 {   // {
                var j = i + 1
                var n = 0
                var digits = 0
                while j < b.count, b[j] >= 48, b[j] <= 57 { n = n * 10 + Int(b[j] - 48); j += 1; digits += 1 }
                if digits > 0, j + 2 < b.count, b[j] == 125, b[j + 1] == 13, b[j + 2] == 10 {
                    let start = j + 3
                    let end = min(b.count, start + n)
                    res.append(Data(b[start..<end]))
                    i = end
                    continue
                }
            }
            i += 1
        }
        return res
    }

    // MARK: - Prílohy

    /// Stiahne celý e-mail, uloží prílohy do ~/Downloads/Message Hub/<predmet>/ a vráti ich zoznam.
    func downloadAttachments(conv: Conversation) -> Result<[Attachment], Error> {
        let comps = conv.key.components(separatedBy: ":")
        guard comps.count >= 3, let a = AccountStore.shared.account(comps[1]), let uid = Int(comps[2]),
              let pw = Keychain.get(a.id) else {
            return .failure(HubError(message: "Účet pre túto správu už neexistuje."))
        }
        let (url, extra) = imapURL(a)
        let data: Data
        switch runCurl([url, "-X", "UID FETCH \(uid) (BODY.PEEK[])"] + extra, user: a.username, pass: pw) {
        case .failure(let e): return .failure(e)
        case .success(let d): data = d
        }
        guard let raw = ImapService.literals(data).first else { return .failure(HubError(message: "Správu sa nepodarilo stiahnuť.")) }
        let parts = MimeParser.attachments(raw)
        if parts.isEmpty { return .failure(HubError(message: "Správa nemá prílohy.")) }

        let safe = (conv.subject ?? "e-mail").components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-").clipped(60)
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/Message Hub/\(safe) (\(uid))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [Attachment] = []
        for (i, p) in parts.enumerated() {
            var name = p.name.isEmpty ? "priloha-\(i + 1)" : p.name
            name = name.replacingOccurrences(of: "/", with: "-")
            let f = dir.appendingPathComponent(name)
            if (try? p.data.write(to: f)) != nil { out.append(Attachment(name: name, path: f.path, mime: p.mime)) }
        }
        return .success(out)
    }

    // MARK: - Zmazanie

    /// Označí správu ako zmazanú a vymaže ju z INBOXu. (Gmail ju tým len presunie do „Všetky správy“.)
    func delete(conv: Conversation) -> Result<Void, Error> {
        let comps = conv.key.components(separatedBy: ":")
        guard comps.count >= 3, let a = AccountStore.shared.account(comps[1]), let uid = Int(comps[2]),
              let pw = Keychain.get(a.id) else {
            return .failure(HubError(message: "Účet pre túto správu už neexistuje."))
        }
        let (url, extra) = imapURL(a)
        if case .failure(let e) = runCurl([url, "-X", "UID STORE \(uid) +FLAGS (\\Seen \\Deleted)"] + extra, user: a.username, pass: pw) {
            return .failure(e)
        }
        _ = runCurl([url, "-X", "UID EXPUNGE \(uid)"] + extra, user: a.username, pass: pw)
        lock.lock(); cache[conv.key] = nil; lock.unlock()
        return .success(())
    }

    // MARK: - Odpoveď

    private func b64Subject(_ s: String) -> String {
        if s.unicodeScalars.allSatisfy({ $0.isASCII }) { return s }
        return "=?UTF-8?B?" + Data(s.utf8).base64EncodedString() + "?="
    }

    func reply(conv: Conversation, text: String) -> Result<Void, Error> {
        let comps = conv.key.components(separatedBy: ":")
        guard comps.count >= 3, let a = AccountStore.shared.account(comps[1]), let uid = Int(comps[2]),
              let pw = Keychain.get(a.id) else {
            return .failure(HubError(message: "Účet pre túto správu už neexistuje."))
        }
        var subject = conv.subject ?? ""
        if !subject.lowercased().hasPrefix("re:") { subject = "Re: " + subject }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let domain = a.email.components(separatedBy: "@").last ?? "messagehub.local"
        var headers = [
            "From: \(a.email)",
            "To: \(conv.target)",
            "Subject: \(b64Subject(subject))",
            "Date: \(df.string(from: Date()))",
            "Message-ID: <\(UUID().uuidString)@\(domain)>",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: base64"
        ]
        if !conv.fallbackHandle.isEmpty {
            headers.append("In-Reply-To: \(conv.fallbackHandle)")
            headers.append("References: \(conv.fallbackHandle)")
        }
        let body = Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        let message = headers.joined(separator: "\r\n") + "\r\n\r\n" + body + "\r\n"

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mh-\(UUID().uuidString).eml")
        do {
            try message.write(to: tmp, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        } catch {
            return .failure(error)
        }
        defer { try? FileManager.default.removeItem(at: tmp) }

        let (url, extra) = smtpURL(a)
        let r = runCurl([url, "--mail-from", a.email, "--mail-rcpt", conv.target, "-T", tmp.path] + extra,
                        user: a.username, pass: pw)
        if case .failure(let e) = r { return .failure(HubError(message: "Odoslanie e-mailu zlyhalo: \(e.localizedDescription)")) }

        // pôvodnú správu označiť ako prečítanú
        let (iurl, iextra) = imapURL(a)
        _ = runCurl([iurl, "-X", "UID STORE \(uid) +FLAGS (\\Seen)"] + iextra, user: a.username, pass: pw)
        lock.lock(); cache[conv.key] = nil; lock.unlock()
        return .success(())
    }
}

// MARK: - MIME

struct ParsedMail {
    var from = ""
    var replyTo = ""
    var subject = ""
    var messageID = ""
    var date: Date?
    var body = ""
    var bulk = false
    var hasAttachments = false
}

enum MimeParser {

    static func latin(_ d: Data) -> String { return String(data: d, encoding: .isoLatin1) ?? "" }

    static func parseHeaders(_ raw: String) -> [String: String] {
        var unfolded: [String] = []
        for line in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), !unfolded.isEmpty {
                unfolded[unfolded.count - 1] += " " + line.trimmed
            } else {
                unfolded.append(line)
            }
        }
        var h: [String: String] = [:]
        for l in unfolded {
            guard let c = l.firstIndex(of: ":") else { continue }
            let name = String(l[l.startIndex..<c]).lowercased().trimmed
            let value = String(l[l.index(after: c)...]).trimmed
            if !name.isEmpty && h[name] == nil { h[name] = value }
        }
        return h
    }

    static func encoding(_ name: String) -> String.Encoding {
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if cf == kCFStringEncodingInvalidId { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    /// RFC 2047: =?utf-8?B?...?= a =?iso-8859-2?Q?...?=
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?"), let re = try? NSRegularExpression(pattern: "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        var prevEncoded = false
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let between = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if !(prevEncoded && between.trimmed.isEmpty) { out += between }
            let charset = ns.substring(with: m.range(at: 1))
            let kind = ns.substring(with: m.range(at: 2)).uppercased()
            let payload = ns.substring(with: m.range(at: 3))
            var data: Data?
            if kind == "B" {
                data = Data(base64Encoded: payload)
            } else {
                data = qpDecode(Data(payload.replacingOccurrences(of: "_", with: " ").utf8))
            }
            if let d = data, let str = String(data: d, encoding: encoding(charset)) { out += str } else { out += ns.substring(with: m.range) }
            last = m.range.location + m.range.length
            prevEncoded = true
        }
        out += ns.substring(from: last)
        return out
    }

    static func qpDecode(_ d: Data) -> Data {
        let b = [UInt8](d)
        var out: [UInt8] = []
        var i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        while i < b.count {
            if b[i] == 61 {   // =
                if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) {
                    out.append(h * 16 + l); i += 3; continue
                }
                if i + 1 < b.count, b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 { i += 3; continue }
            }
            out.append(b[i])
            i += 1
        }
        return Data(out)
    }

    static func param(_ header: String, _ name: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: name + "\\s*=\\s*(\"([^\"]*)\"|([^;\\s]+))", options: .caseInsensitive) else { return nil }
        let ns = header as NSString
        guard let m = re.firstMatch(in: header, range: NSRange(location: 0, length: ns.length)) else { return nil }
        if m.range(at: 2).location != NSNotFound { return ns.substring(with: m.range(at: 2)) }
        if m.range(at: 3).location != NSNotFound { return ns.substring(with: m.range(at: 3)) }
        return nil
    }

    static func decodeLeaf(headers: [String: String], body: String) -> (String, Bool) {
        let ct = (headers["content-type"] ?? "text/plain").lowercased()
        let cte = (headers["content-transfer-encoding"] ?? "7bit").lowercased().trimmed
        let charset = param(headers["content-type"] ?? "", "charset") ?? "utf-8"
        var raw = Data(body.utf8)
        if let l = body.data(using: .isoLatin1) { raw = l }
        var decoded = raw
        if cte == "base64" {
            var s = String(data: raw, encoding: .ascii)?.filter { !$0.isWhitespace } ?? ""
            s = String(s.prefix(s.count - s.count % 4))
            decoded = Data(base64Encoded: s) ?? Data()
        } else if cte == "quoted-printable" {
            decoded = qpDecode(raw)
        }
        var text = String(data: decoded, encoding: encoding(charset)) ?? String(data: decoded, encoding: .utf8) ?? String(data: decoded, encoding: .isoLatin1) ?? ""
        let isHTML = ct.contains("text/html")
        if isHTML { text = stripHTML(text) }
        return (text, isHTML)
    }

    static func stripHTML(_ s: String) -> String {
        var t = s
        for pat in ["<style[^>]*>.*?</style>", "<script[^>]*>.*?</script>", "<!--.*?-->"] {
            if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: " ")
            }
        }
        t = t.replacingOccurrences(of: "<br[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
        t = t.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t
    }

    /// Nájde najlepšiu textovú časť (text/plain, inak HTML) – aj v zanorených multipart správach.
    static func bestText(headers: [String: String], body: String, depth: Int = 0) -> String {
        let ctRaw = headers["content-type"] ?? "text/plain"
        if ctRaw.lowercased().hasPrefix("multipart/"), depth < 4, let boundary = param(ctRaw, "boundary") {
            let norm = body.replacingOccurrences(of: "\r\n", with: "\n")
            var plain: String?
            var html: String?
            for chunk in norm.components(separatedBy: "--" + boundary).dropFirst() {
                var part = chunk
                if part.hasPrefix("--") { break }
                if part.hasPrefix("\n") { part.removeFirst() }
                let split = part.range(of: "\n\n")
                let hdr = split.map { String(part[part.startIndex..<$0.lowerBound]) } ?? part
                let bdy = split.map { String(part[$0.upperBound...]) } ?? ""
                let ph = parseHeaders(hdr)
                let pct = (ph["content-type"] ?? "text/plain").lowercased()
                if (ph["content-disposition"] ?? "").lowercased().hasPrefix("attachment") { continue }
                if pct.hasPrefix("multipart/") {
                    let t = bestText(headers: ph, body: bdy, depth: depth + 1)
                    if plain == nil && !t.trimmed.isEmpty { plain = t }
                } else if pct.hasPrefix("text/plain") {
                    if plain == nil { plain = decodeLeaf(headers: ph, body: bdy).0 }
                } else if pct.hasPrefix("text/html") {
                    if html == nil { html = decodeLeaf(headers: ph, body: bdy).0 }
                }
            }
            return plain ?? html ?? ""
        }
        if !ctRaw.lowercased().hasPrefix("text/") { return "[príloha]" }
        return decodeLeaf(headers: headers, body: body).0
    }

    /// Všetky prílohy (aj vložené obrázky) z celej správy.
    static func attachments(_ raw: Data) -> [(name: String, mime: String, data: Data)] {
        let s = latin(raw).replacingOccurrences(of: "\r\n", with: "\n")
        guard let split = s.range(of: "\n\n") else { return [] }
        let h = parseHeaders(String(s[s.startIndex..<split.lowerBound]))
        var out: [(name: String, mime: String, data: Data)] = []
        collect(headers: h, body: String(s[split.upperBound...]), depth: 0, into: &out)
        return out
    }

    private static func collect(headers h: [String: String], body: String, depth: Int, into out: inout [(name: String, mime: String, data: Data)]) {
        let ctRaw = h["content-type"] ?? "text/plain"
        let ct = ctRaw.lowercased()
        if ct.hasPrefix("multipart/"), depth < 6, let boundary = param(ctRaw, "boundary") {
            for chunk in body.components(separatedBy: "--" + boundary).dropFirst() {
                var part = chunk
                if part.hasPrefix("--") { break }
                if part.hasPrefix("\n") { part.removeFirst() }
                guard let r = part.range(of: "\n\n") else { continue }
                collect(headers: parseHeaders(String(part[part.startIndex..<r.lowerBound])),
                        body: String(part[r.upperBound...]), depth: depth + 1, into: &out)
            }
            return
        }
        let disp = h["content-disposition"] ?? ""
        let fname = param(disp, "filename") ?? param(ctRaw, "name") ?? ""
        let isAttachment = disp.lowercased().hasPrefix("attachment") || !fname.isEmpty
            || (!ct.hasPrefix("text/") && !ct.hasPrefix("multipart/"))
        guard isAttachment else { return }
        let cte = (h["content-transfer-encoding"] ?? "").lowercased().trimmed
        let rawData = body.data(using: .isoLatin1) ?? Data()
        var data = rawData
        if cte == "base64" {
            let b = (String(data: rawData, encoding: .ascii) ?? "").filter { !$0.isWhitespace }
            data = Data(base64Encoded: String(b.prefix(b.count - b.count % 4))) ?? Data()
        } else if cte == "quoted-printable" {
            data = qpDecode(rawData)
        }
        if data.isEmpty { return }
        let mime = ct.components(separatedBy: ";").first?.trimmed ?? "application/octet-stream"
        out.append((name: decodeWords(fname), mime: mime, data: data))
    }

    static func parse(header: Data, text: Data) -> ParsedMail {
        let h = parseHeaders(latin(header))
        var m = ParsedMail()
        m.from = decodeWords(h["from"] ?? "")
        m.replyTo = decodeWords(h["reply-to"] ?? "")
        m.subject = decodeWords(h["subject"] ?? "(bez predmetu)")
        m.messageID = h["message-id"] ?? ""
        if let d = h["date"] {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            for f in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z"] {
                df.dateFormat = f
                let cleaned = d.replacingOccurrences(of: "\\s*\\(.*\\)$", with: "", options: .regularExpression)
                if let parsed = df.date(from: cleaned) { m.date = parsed; break }
            }
        }
        let ctype = (h["content-type"] ?? "").lowercased()
        m.hasAttachments = ctype.hasPrefix("multipart/mixed") || ctype.hasPrefix("application/")
            || latin(text).lowercased().contains("content-disposition: attachment")
        let precedence = (h["precedence"] ?? "").lowercased()
        m.bulk = h["list-unsubscribe"] != nil || h["list-id"] != nil
            || precedence == "bulk" || precedence == "list" || precedence == "junk"
            || (h["auto-submitted"] ?? "no").lowercased() != "no"

        var body = bestText(headers: h, body: latin(text))
        body = body.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = body.components(separatedBy: "\n").filter { !$0.trimmed.hasPrefix(">") }
        body = lines.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmed
        m.body = body.clipped(1500)
        return m
    }
}
