import Foundation
import AppKit

/// Automatické aktualizácie cez GitHub Releases (bez externých knižníc).
/// Princíp: zistí najnovší release → stiahne .zip s „Message Hub.app“ → po ukončení appky
/// nahradí jej balík a spustí ju znova.
final class Updater: ObservableObject {
    static let shared = Updater()

    static let repo = "s6f8ws6nmf-wq/Message-Hub"

    @Published var status = ""
    @Published var availableVersion: String?
    @Published var busy = false

    private var downloadURL: URL?
    private var timer: Timer?

    var currentVersion: String {
        return (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    func start() {
        guard Bundle.main.bundleIdentifier != nil else { return }   // len z .app balíka
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.check(manual: false)
        }
    }

    private func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func check(manual: Bool) {
        if busy { return }
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 20
        if manual { status = "Kontrolujem aktualizácie…" }
        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                guard err == nil, let data = data,
                      let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let tag = o["tag_name"] as? String else {
                    if manual { self.status = "Nepodarilo sa skontrolovať aktualizácie (zatiaľ nie je žiadny release?)." }
                    return
                }
                let assets = o["assets"] as? [[String: Any]] ?? []
                let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
                guard self.isNewer(tag, than: self.currentVersion), let link = zip?["browser_download_url"] as? String,
                      let dl = URL(string: link) else {
                    self.availableVersion = nil
                    if manual { self.status = "Máš najnovšiu verziu (\(self.currentVersion))." }
                    return
                }
                self.availableVersion = tag
                self.downloadURL = dl
                self.status = "Dostupná nová verzia \(tag)."
                if Settings.shared.autoInstallUpdates {
                    self.install()
                } else {
                    HubStore.shared.notify(title: "Message Hub", body: "Dostupná nová verzia \(tag) – nainštaluj ju v Nastaveniach.", channel: .imessage)
                }
            }
        }.resume()
    }

    func install() {
        guard let dl = downloadURL, !busy else { return }
        busy = true
        status = "Sťahujem aktualizáciu…"
        URLSession.shared.downloadTask(with: dl) { tmp, _, err in
            DispatchQueue.main.async {
                guard let tmp = tmp, err == nil else {
                    self.busy = false
                    self.status = "Sťahovanie zlyhalo: \(err?.localizedDescription ?? "neznáma chyba")"
                    return
                }
                self.apply(zip: tmp)
            }
        }.resume()
    }

    private func apply(zip: URL) {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("MessageHubUpdate-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let zipPath = work.appendingPathComponent("update.zip")
            try fm.moveItem(at: zip, to: zipPath)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zipPath.path, work.path]
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw HubError(message: "rozbalenie zlyhalo") }
            let newApp = work.appendingPathComponent("Message Hub.app")
            guard fm.fileExists(atPath: newApp.path) else { throw HubError(message: "v balíku chýba Message Hub.app") }

            let target = Bundle.main.bundlePath
            let pid = ProcessInfo.processInfo.processIdentifier
            let script = """
            #!/bin/bash
            while kill -0 \(pid) 2>/dev/null; do sleep 0.5; done
            rm -rf "\(target)"
            cp -R "\(newApp.path)" "\(target)"
            xattr -dr com.apple.quarantine "\(target)" 2>/dev/null
            open "\(target)"
            rm -rf "\(work.path)"
            """
            let scriptURL = work.appendingPathComponent("install.sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            let runner = Process()
            runner.executableURL = URL(fileURLWithPath: "/bin/bash")
            runner.arguments = ["-c", "nohup /bin/bash '\(scriptURL.path)' >/dev/null 2>&1 &"]
            try runner.run()
            status = "Inštalujem, aplikácia sa reštartuje…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
        } catch {
            busy = false
            status = "Inštalácia zlyhala: \(error.localizedDescription)"
        }
    }
}
