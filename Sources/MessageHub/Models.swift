import Foundation
import SwiftUI

enum Channel: String, CaseIterable, Identifiable {
    case imessage, whatsapp, messenger, telegram, mail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .imessage: return "iMessage"
        case .whatsapp: return "WhatsApp"
        case .messenger: return "Messenger"
        case .telegram: return "Telegram"
        case .mail: return "E-mail"
        }
    }

    var symbol: String {
        switch self {
        case .imessage: return "message.fill"
        case .whatsapp: return "phone.fill"
        case .messenger: return "bubble.left.and.bubble.right.fill"
        case .telegram: return "paperplane.fill"
        case .mail: return "envelope.fill"
        }
    }

    var color: Color {
        switch self {
        case .imessage: return Color.blue
        case .whatsapp: return Color.green
        case .messenger: return Color.purple
        case .telegram: return Color(red: 0.16, green: 0.62, blue: 0.86)
        case .mail: return Color.orange
        }
    }

    var isWeb: Bool { self == .whatsapp || self == .messenger || self == .telegram }
}

struct ChatLine: Hashable {
    var fromMe: Bool
    var text: String
    var date: Date?
    var sender: String?
    var attachments: [Attachment] = []
}

/// Príloha správy (obrázok, video, súbor). `path` = súbor na disku.
struct Attachment: Hashable {
    var name: String
    var path: String
    var mime: String

    var isImage: Bool {
        let e = (path as NSString).pathExtension.lowercased()
        return mime.hasPrefix("image/") || ["jpg", "jpeg", "png", "gif", "heic", "heif", "tiff", "webp"].contains(e)
    }
    var isVideo: Bool {
        let e = (path as NSString).pathExtension.lowercased()
        return mime.hasPrefix("video/") || ["mov", "mp4", "m4v", "avi"].contains(e)
    }
}

struct Conversation: Identifiable, Hashable {
    let channel: Channel
    let key: String            // iMessage: chat guid, Mail: id správy, web: meno chatu
    var title: String
    var isGroup: Bool
    var lastText: String
    var lastDate: Date
    var lastFromMe: Bool
    var unread: Int
    var lines: [ChatLine]
    var target: String         // kam odoslať (guid / e-mailová adresa / meno chatu)
    var subject: String?
    var lastKey: String        // podpis poslednej správy (na detekciu novej správy)
    var fallbackHandle: String = ""
    var accountLabel: String = ""
    var isBulk: Bool = false
    var hasAttachments: Bool = false

    var id: String { channel.rawValue + ":" + key }
    var needsReply: Bool { !lastFromMe }
}

struct Draft: Identifiable {
    let id = UUID()
    let conv: Conversation
    var text: String
    let created = Date()
}

enum ActivityKind: String {
    case sent, draft, skipped, error, info

    var symbol: String {
        switch self {
        case .sent: return "paperplane.fill"
        case .draft: return "pencil"
        case .skipped: return "forward.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .sent: return Color.green
        case .draft: return Color.blue
        case .skipped: return Color.gray
        case .error: return Color.red
        case .info: return Color.secondary
        }
    }
}

struct ActivityItem: Identifiable {
    let id = UUID()
    let date = Date()
    let kind: ActivityKind
    let channel: Channel
    let title: String
    let text: String
}

struct SummaryItem: Identifiable {
    let id = UUID()
    let convID: String
    let title: String
    let channel: Channel
    let what: String
    let priority: Int          // 1 = urgentné, 2 = dnes, 3 = neskôr
    let suggested: String
}

struct SummaryResult {
    var overview: String
    var items: [SummaryItem]
    var date: Date
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func clipped(_ n: Int) -> String {
        if count <= n { return self }
        return String(prefix(n)) + "…"
    }
}
