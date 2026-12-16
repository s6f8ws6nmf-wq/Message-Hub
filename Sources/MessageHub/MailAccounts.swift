import Foundation
import Security

/// Jeden IMAP/SMTP e-mailový účet. Heslo sa ukladá do Kľúčenky, nie sem.
struct MailAccount: Identifiable, Codable, Hashable {
    var id: String
    var email: String
    var username: String
    var imapHost: String
    var imapPort: Int
    var smtpHost: String
    var smtpPort: Int
    var enabled: Bool
}

struct MailPreset {
    let name: String
    let imapHost: String
    let imapPort: Int
    let smtpHost: String
    let smtpPort: Int
    let note: String

    static let all: [MailPreset] = [
        MailPreset(name: "Vlastný server", imapHost: "", imapPort: 993, smtpHost: "", smtpPort: 465,
                   note: "Zadaj adresy IMAP a SMTP servera od svojho poskytovateľa (firemný e-mail, Websupport, Zoznam…)."),
        MailPreset(name: "Gmail", imapHost: "imap.gmail.com", imapPort: 993, smtpHost: "smtp.gmail.com", smtpPort: 465,
                   note: "Použi „heslo aplikácie“: Účet Google → Zabezpečenie → 2-krokové overenie → Heslá aplikácií. Bežné heslo nefunguje."),
        MailPreset(name: "iCloud", imapHost: "imap.mail.me.com", imapPort: 993, smtpHost: "smtp.mail.me.com", smtpPort: 587,
                   note: "Použi heslo pre aplikáciu z appleid.apple.com → Prihlásenie a zabezpečenie → Hesla pre aplikácie."),
        MailPreset(name: "Yahoo", imapHost: "imap.mail.yahoo.com", imapPort: 993, smtpHost: "smtp.mail.yahoo.com", smtpPort: 465,
                   note: "Potrebuješ heslo aplikácie (Zabezpečenie účtu → Vygenerovať heslo aplikácie)."),
        MailPreset(name: "Seznam", imapHost: "imap.seznam.cz", imapPort: 993, smtpHost: "smtp.seznam.cz", smtpPort: 465,
                   note: "V nastaveniach Seznam e-mailu povoľ prístup cez externé aplikácie (IMAP/SMTP)."),
        MailPreset(name: "Outlook / Microsoft 365", imapHost: "outlook.office365.com", imapPort: 993, smtpHost: "smtp.office365.com", smtpPort: 587,
                   note: "Pozor: Outlook.com a väčšina firemných Microsoft účtov už neumožňuje prihlásenie heslom (len OAuth), takže to nemusí fungovať.")
    ]
}

enum Keychain {
    private static let service = "sk.messagehub.app.mail"

    private static func query(_ id: String) -> [String: Any] {
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: id]
    }

    static func set(_ password: String, for id: String) {
        SecItemDelete(query(id) as CFDictionary)
        var q = query(id)
        q[kSecValueData as String] = password.data(using: .utf8) ?? Data()
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(_ id: String) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data {
            return String(data: d, encoding: .utf8)
        }
        return nil
    }

    static func delete(_ id: String) {
        SecItemDelete(query(id) as CFDictionary)
    }
}

final class AccountStore: ObservableObject {
    static let shared = AccountStore()
    private let key = "mailAccounts"

    @Published var accounts: [MailAccount] {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: "mailAccounts"),
           let list = try? JSONDecoder().decode([MailAccount].self, from: data) {
            accounts = list
        } else {
            accounts = []
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func add(_ account: MailAccount, password: String) {
        Keychain.set(password, for: account.id)
        accounts.append(account)
    }

    func remove(_ id: String) {
        Keychain.delete(id)
        accounts.removeAll { $0.id == id }
    }

    func setEnabled(_ id: String, _ on: Bool) {
        if let i = accounts.firstIndex(where: { $0.id == id }) { accounts[i].enabled = on }
    }

    func account(_ id: String) -> MailAccount? {
        return accounts.first { $0.id == id }
    }
}
