import AppKit
import WebKit

struct WebChat {
    var name: String
    var preview: String
    var unread: Int
    var fromMe: Bool
    var group: Bool
    var recent: Bool
}

struct ThreadInfo {
    var lines: [ChatLine]
    var isGroup: Bool
}

/// Jeden webový kanál (WhatsApp Web / Facebook Messages) v WKWebView.
/// Stránka ostáva načítaná po celý čas, takže prichádzajú notifikácie aj stav neprečítaných.
final class WebChannel: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let channel: Channel
    let webView: WKWebView
    var onState: ((String, [WebChat]) -> Void)?
    var onNotification: ((String, String) -> Void)?

    private static let allowedHosts = ["whatsapp.com", "whatsapp.net", "facebook.com", "fbcdn.net",
                                       "messenger.com", "fb.com", "facebook.net", "fbsbx.com", "telegram.org", "t.me"]

    init(channel: Channel) {
        self.channel = channel
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let ucc = WKUserContentController()
        cfg.userContentController = ucc
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        ucc.add(self, name: "hub")
        ucc.addUserScript(WKUserScript(source: JS.shim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let site: String
        switch channel {
        case .whatsapp: site = JS.whatsapp
        case .telegram: site = JS.telegram
        default: site = JS.messenger
        }
        ucc.addUserScript(WKUserScript(source: site, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView.customUserAgent = Config.userAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func load() {
        let s: String
        switch channel {
        case .whatsapp: s = Config.whatsappURL
        case .telegram: s = Config.telegramURL
        default: s = Config.messengerURL
        }
        if let url = URL(string: s) { webView.load(URLRequest(url: url)) }
    }

    func reload() { webView.reload() }

    // MARK: Správy z JavaScriptu

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "state" {
            let title = body["title"] as? String ?? ""
            var chats: [WebChat] = []
            for c in (body["chats"] as? [[String: Any]] ?? []) {
                chats.append(WebChat(name: c["name"] as? String ?? "",
                                     preview: c["preview"] as? String ?? "",
                                     unread: (c["unread"] as? NSNumber)?.intValue ?? 0,
                                     fromMe: (c["fromMe"] as? Bool) ?? false,
                                     group: (c["group"] as? Bool) ?? false,
                                     recent: (c["recent"] as? Bool) ?? false))
            }
            onState?(title, chats)
        } else if type == "notification" {
            onNotification?(body["title"] as? String ?? "", body["body"] as? String ?? "")
        }
    }

    // MARK: Navigácia / okná

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url,
           let host = url.host, !WebChannel.allowedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.begin { r in completionHandler(r == .OK ? panel.urls : nil) }
    }

    // MARK: JS pomocníci

    static func lit(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              var str = String(data: data, encoding: .utf8) else { return "\"\"" }
        str.removeFirst()
        str.removeLast()
        return str
    }

    private func js(_ code: String, _ completion: @escaping (Any?) -> Void) {
        webView.evaluateJavaScript(code) { result, _ in
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: Operácie s chatmi

    func openChat(name: String, completion: @escaping (Bool) -> Void) {
        js("window.hubOpenChat ? window.hubOpenChat(\(WebChannel.lit(name))) : false") { r in
            if (r as? Bool) != true { completion(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { completion(true) }
        }
    }

    static func saveDataURL(_ s: String) -> String? {
        guard let r = s.range(of: "base64,"), let data = Data(base64Encoded: String(s[r.upperBound...])) else { return nil }
        let dir = NSTemporaryDirectory() + "MessageHubWeb"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + UUID().uuidString + ".jpg"
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil ? path : nil
    }

    func readThread(completion: @escaping (ThreadInfo?) -> Void) {
        js("window.hubReadThread ? window.hubReadThread() : ''") { r in
            guard let s = r as? String, let data = s.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (o["ok"] as? Bool) == true else { completion(nil); return }
            var lines: [ChatLine] = []
            for l in (o["lines"] as? [[String: Any]] ?? []) {
                var line = ChatLine(fromMe: (l["out"] as? Bool) ?? false,
                                    text: l["text"] as? String ?? "",
                                    date: nil,
                                    sender: l["sender"] as? String)
                for d in (l["images"] as? [String] ?? []) {
                    if let p = WebChannel.saveDataURL(d) { line.attachments.append(Attachment(name: "Fotka", path: p, mime: "image/jpeg")) }
                }
                lines.append(line)
            }
            completion(ThreadInfo(lines: lines, isGroup: (o["group"] as? Bool) ?? false))
        }
    }

    /// Skutočné stlačenie Enter (keď tlačidlo „odoslať“ nenájdeme).
    private func pressReturn() {
        guard let win = webView.window else { return }
        win.makeFirstResponder(webView)
        for down in [true, false] {
            if let ev = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: win.windowNumber, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r",
                                         isARepeat: false, keyCode: 36) {
                win.sendEvent(ev)
            }
        }
    }

    func sendMessage(to name: String, text: String, requireIncomingLast: Bool,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        openChat(name: name) { ok in
            guard ok else {
                completion(.failure(HubError(message: "Nepodarilo sa otvoriť chat „\(name)“ v \(self.channel.title). Je zoznam chatov prihlásený a viditeľný?")))
                return
            }
            self.readThread { info in
                if requireIncomingLast, let last = info?.lines.last, last.fromMe {
                    completion(.failure(HubError(message: "Medzitým si už odpísal(a) – neodosielam.")))
                    return
                }
                self.js("window.hubInsert ? window.hubInsert(\(WebChannel.lit(text))) : 'nofn'") { r in
                    guard (r as? String) == "ok" else {
                        completion(.failure(HubError(message: "Nenašiel som pole na písanie správy v \(self.channel.title).")))
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        self.js("window.hubClickSend ? window.hubClickSend() : false") { r2 in
                            if (r2 as? Bool) != true { self.pressReturn() }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { completion(.success(())) }
                        }
                    }
                }
            }
        }
    }
}
