import Foundation

/// E-maily cez Apple Mail (AppleScript). V Mail.app musí byť nastavený aspoň jeden účet.
final class MailService {

    private static let fetchScript = """
    tell application "Mail"
        set outText to ""
        set theMsgs to (messages of inbox whose read status is false)
        set n to count of theMsgs
        if n > 20 then set n to 20
        repeat with i from 1 to n
            set m to item i of theMsgs
            set c to ""
            try
                set c to content of m
            end try
            if (length of c) > 900 then set c to text 1 thru 900 of c
            set d to ""
            try
                set d to ((date received of m) as «class isot» as string)
            end try
            set outText to outText & (id of m as string) & "<<F>>" & (sender of m) & "<<F>>" & (subject of m) & "<<F>>" & d & "<<F>>" & c & "<<R>>"
        end repeat
        return outText
    end tell
    """

    func fetch() -> Result<[Conversation], Error> {
        switch AppleScript.run(MailService.fetchScript) {
        case .failure(let e):
            return .failure(HubError(message: "Mail: \(e.localizedDescription)"))
        case .success(let out):
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            df.locale = Locale(identifier: "en_US_POSIX")
            var result: [Conversation] = []
            for rec in out.components(separatedBy: "<<R>>") where !rec.trimmed.isEmpty {
                let f = rec.components(separatedBy: "<<F>>")
                if f.count < 5 { continue }
                let id = f[0].trimmed
                let sender = f[1]
                let subject = f[2]
                let date = df.date(from: f[3].trimmed) ?? Date()
                let body = f[4].trimmed
                let (rawName, addr) = MailService.splitSender(sender)
                let resolved = ContactResolver.shared.name(for: addr)
                let name = resolved == addr ? rawName : resolved
                let line = ChatLine(fromMe: false, text: body, date: date, sender: name)
                var conv = Conversation(channel: .mail, key: id, title: name, isGroup: false,
                                        lastText: subject + " — " + body.replacingOccurrences(of: "\n", with: " ").clipped(160),
                                        lastDate: date, lastFromMe: false, unread: 1,
                                        lines: [line], target: addr, subject: subject, lastKey: id)
                conv.fallbackHandle = addr
                result.append(conv)
            }
            return .success(result.sorted { $0.lastDate > $1.lastDate })
        }
    }

    static func splitSender(_ s: String) -> (String, String) {
        if let lt = s.lastIndex(of: "<"), let gt = s.lastIndex(of: ">"), lt < gt {
            let addr = String(s[s.index(after: lt)..<gt]).trimmed
            var name = String(s[s.startIndex..<lt]).trimmed
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            return (name.isEmpty ? addr : name, addr)
        }
        return (s.trimmed, s.trimmed)
    }

    /// Odpovie na e-mail (nová správa s „Re:“) a pôvodnú označí ako prečítanú.
    func reply(conv: Conversation, text: String) -> Result<Void, Error> {
        let script = """
        on run argv
            set theTo to item 1 of argv
            set theSubject to item 2 of argv
            set theBody to item 3 of argv
            set theId to item 4 of argv
            tell application "Mail"
                set m to make new outgoing message with properties {subject:theSubject, content:theBody, visible:false}
                tell m to make new to recipient at end of to recipients with properties {address:theTo}
                send m
                try
                    set read status of (first message of inbox whose id is (theId as integer)) to true
                end try
            end tell
        end run
        """
        var subject = conv.subject ?? ""
        if !subject.lowercased().hasPrefix("re:") { subject = "Re: " + subject }
        switch AppleScript.run(script, args: [conv.target, subject, text, conv.key]) {
        case .success: return .success(())
        case .failure(let e): return .failure(HubError(message: "Mail: \(e.localizedDescription)"))
        }
    }
}
