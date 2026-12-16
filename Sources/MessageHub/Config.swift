import Foundation

/// Pevná konfigurácia aplikácie.
/// Groq kľúč: vlož ho v aplikácii (Nastavenia → Groq AI), alebo ho natvrdo zapíš nižšie
/// (GitHub ho však pri push-i na verejný repozitár zablokuje a Groq ho môže zneplatniť).
enum Config {
    static let groqAPIKey = ""
    static let groqEndpoint = "https://api.groq.com/openai/v1/chat/completions"
    static let groqModelsEndpoint = "https://api.groq.com/openai/v1/models"
    static let defaultModel = "llama-3.3-70b-versatile"

    static let whatsappURL = "https://web.whatsapp.com/"
    // messenger.com bol od 15. 4. 2026 vypnutý a presmeruje na facebook.com/messages
    static let messengerURL = "https://www.facebook.com/messages/"

    static let telegramURL = "https://web.telegram.org/k/"

    // Safari 16.6 – najnovší WebKit dostupný na Big Sur; WhatsApp Web ho akceptuje
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Safari/605.1.15"
}
