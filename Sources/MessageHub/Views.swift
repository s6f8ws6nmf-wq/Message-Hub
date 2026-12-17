import SwiftUI
import AppKit

// MARK: - Hlavné okno

struct ContentView: View {
    @ObservedObject var store = HubStore.shared
    @ObservedObject var settings = Settings.shared

    @State private var sideW: CGFloat = DragDivider.saved("sidebarWidth", 220)

    var body: some View {
        HStack(spacing: 0) {
            if store.sidebarVisible {
                SidebarView(compact: sideW < 130)
                    .frame(width: sideW)
                DragDivider(width: $sideW, minW: 60, maxW: 380, key: "sidebarWidth")
            }
            ZStack {
                // Webové kanály zostávajú stále načítané (kvôli notifikáciám a badge)
                WebHostView(channel: .whatsapp, enabled: settings.whatsappEnabled)
                    .opacity(store.pane == .whatsapp ? 1 : 0)
                    .allowsHitTesting(store.pane == .whatsapp)
                WebHostView(channel: .messenger, enabled: settings.messengerEnabled)
                    .opacity(store.pane == .messenger ? 1 : 0)
                    .allowsHitTesting(store.pane == .messenger)
                WebHostView(channel: .telegram, enabled: settings.telegramEnabled)
                    .opacity(store.pane == .telegram ? 1 : 0)
                    .allowsHitTesting(store.pane == .telegram)
                paneContent
            }
            .overlay(paneCloseButton, alignment: .topTrailing)
            .overlay(sidebarShowButton, alignment: .topLeading)
            .frame(minWidth: 560)
        }
        .frame(minWidth: 700, minHeight: 500)
    }

    /// X: zavrie AI súhrn, návrhy, nastavenia alebo webový panel a vráti sa do schránky.
    @ViewBuilder private var paneCloseButton: some View {
        if store.pane != .inbox {
            Button(action: { store.pane = .inbox }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.gray.opacity(0.18)))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Zavrieť a vrátiť sa do schránky (Esc)")
            .keyboardShortcut(.cancelAction)
            .padding(10)
        }
    }

    /// Keď je bočný panel skrytý, mimo schránky ho ukáže toto tlačidlo.
    @ViewBuilder private var sidebarShowButton: some View {
        if !store.sidebarVisible && store.pane != .inbox {
            Button(action: { store.sidebarVisible = true }) {
                Image(systemName: "sidebar.left")
                    .foregroundColor(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.gray.opacity(0.18)))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Zobraziť bočný panel (⌃⌘S)")
            .padding(10)
        }
    }

    @ViewBuilder
    private var paneContent: some View {
        switch store.pane {
        case .inbox:
            InboxView().background(Color(NSColor.windowBackgroundColor))
        case .summary:
            SummaryView().background(Color(NSColor.windowBackgroundColor))
        case .activity:
            ActivityView().background(Color(NSColor.windowBackgroundColor))
        case .settings:
            SettingsView().background(Color(NSColor.windowBackgroundColor))
        case .whatsapp:
            if !settings.whatsappEnabled { DisabledView(name: "WhatsApp") } else { Color.clear.allowsHitTesting(false) }
        case .messenger:
            if !settings.messengerEnabled { DisabledView(name: "Messenger") } else { Color.clear.allowsHitTesting(false) }
        case .telegram:
            if !settings.telegramEnabled { DisabledView(name: "Telegram") } else { Color.clear.allowsHitTesting(false) }
        }
    }
}

struct DisabledView: View {
    let name: String
    var body: some View {
        VStack(spacing: 8) {
            Text("\(name) je vypnutý").font(.title3)
            Text("Zapni ho v Nastaveniach → Kanály a notifikácie.").foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

struct WebHostView: NSViewRepresentable {
    let channel: Channel
    let enabled: Bool

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        if enabled {
            let wv = HubStore.shared.ensureWeb(channel).webView
            wv.frame = host.bounds
            wv.autoresizingMask = [.width, .height]
            host.addSubview(wv)
        }
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if !enabled && !nsView.subviews.isEmpty {
            nsView.subviews.forEach { $0.removeFromSuperview() }
        }
        if enabled && nsView.subviews.isEmpty {
            let wv = HubStore.shared.ensureWeb(channel).webView
            wv.frame = nsView.bounds
            wv.autoresizingMask = [.width, .height]
            nsView.addSubview(wv)
        }
    }
}

// MARK: - Bočný panel

struct SidebarView: View {
    var compact: Bool = false
    @ObservedObject var store = HubStore.shared
    @ObservedObject var settings = Settings.shared

    private var visible: [Channel] { return store.channelOrder.filter { settings.isEnabled($0) } }
    @State private var expanded: Bool = UserDefaults.standard.object(forKey: "channelsExpanded") as? Bool ?? true
    @State private var dragging: Channel?

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: 4) {
            if !compact {
                Text("Message Hub")
                    .font(.title2).bold()
                    .padding(.horizontal, 8).padding(.bottom, 6)
            }
            actionButton("AI prehľad správ", "sparkles", .purple, 0) { store.pane = .summary }
            actionButton("Návrhy odpovedí", "text.bubble", .blue, store.drafts.count) { store.pane = .activity }
            Divider().padding(.vertical, 6)
            ScrollView {
                VStack(alignment: compact ? .center : .leading, spacing: 4) {
                    channelRow(title: "Všetky správy", symbol: "tray.full.fill", color: .accentColor, count: store.totalUnread, tag: "all", web: nil)
                    if compact {
                        channelList
                    } else {
                        DisclosureGroup(isExpanded: Binding(get: { expanded }, set: { expanded = $0; UserDefaults.standard.set($0, forKey: "channelsExpanded") })) {
                            channelList
                        } label: {
                            Text("Kanály · poradie zmeníš ťahaním").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.leading, 4)
                    }
                }
            }
            if !compact { UpdateBanner() }
            item(.settings, "Nastavenia", "gearshape.fill")
        }
        .padding(compact ? 6 : 10)
        .frame(maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var channelList: some View {
        VStack(alignment: compact ? .center : .leading, spacing: 2) {
            ForEach(visible) { ch in
                channelRow(title: ch.title, symbol: ch.symbol, color: ch.color, count: store.unread(ch),
                           tag: ch.rawValue, web: store.paneFor(ch))
                    .opacity(dragging == ch ? 0.4 : 1)
                    .onDrag {
                        dragging = ch
                        return NSItemProvider(object: ch.rawValue as NSString)
                    }
                    .onDrop(of: ["public.utf8-plain-text", "public.plain-text"],
                            delegate: ChannelDropDelegate(target: ch, visible: visible, dragging: $dragging))
            }
            if settings.isEnabled(.imessage) {
                channelRow(title: "SMS", symbol: "text.bubble", color: .green, count: store.unreadSub("SMS;"), tag: "sms", web: nil)
                channelRow(title: "RCS", symbol: "ellipsis.bubble", color: Color(NSColor.systemTeal), count: store.unreadSub("RCS;"), tag: "rcs", web: nil)
            }
        }
    }

    private func countBubble(_ n: Int) -> some View {
        Text(n > 99 ? "99+" : "\(n)")
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Capsule().fill(Color.red))
    }

    private func actionButton(_ title: String, _ symbol: String, _ color: Color, _ count: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if compact {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color))
                    if count > 0 { countBubble(count).offset(x: 4, y: -4) }
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                    Text(title).fontWeight(.medium)
                    Spacer()
                    if count > 0 {
                        Text("\(count)").font(.caption).bold()
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.white.opacity(0.3)).clipShape(Capsule())
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(PlainButtonStyle())
        .help(title)
    }

    @ViewBuilder
    private func channelRow(title: String, symbol: String, color: Color, count: Int, tag: String, web: Pane?) -> some View {
        if compact {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbol)
                    .foregroundColor(isOn(tag) ? .white : color)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isOn(tag) ? color : color.opacity(0.15)))
                if count > 0 { countBubble(count).offset(x: 6, y: -4) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onTapGesture { store.channelFilter = tag; store.pane = .inbox }
            .help(title)
        } else {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundColor(isOn(tag) ? .white : color)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(isOn(tag) ? color : color.opacity(0.15)))
                Text(title).fontWeight(isOn(tag) ? .semibold : .regular)
                Spacer()
                if let w = web {
                    Button(action: { store.pane = w }) { Image(systemName: "globe") }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(store.pane == w ? color : .secondary)
                        .help("Otvoriť webovú verziu")
                }
                if count > 0 { Badge(n: count) }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOn(tag) ? color.opacity(0.18) : Color.clear))
            .contentShape(Rectangle())
            .onTapGesture { store.channelFilter = tag; store.pane = .inbox }
        }
    }

    private func isOn(_ tag: String) -> Bool {
        return store.pane == .inbox && store.channelFilter == tag
    }

    private func item(_ p: Pane, _ title: String, _ symbol: String) -> some View {
        Button(action: { store.pane = p }) {
            HStack {
                Image(systemName: symbol).frame(width: 20)
                if !compact {
                    Text(title)
                    Spacer()
                }
            }
            .frame(maxWidth: compact ? .infinity : nil)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(store.pane == p ? Color.accentColor.opacity(0.2) : Color.clear)
            .cornerRadius(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .help(title)
    }
}

struct Badge: View {
    let n: Int
    var body: some View {
        Text(n > 99 ? "99+" : String(n))
            .font(.caption).bold()
            .foregroundColor(.white)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Color.red))
            .shadow(color: Color.red.opacity(0.35), radius: 2, y: 1)
    }
}

// MARK: - Schránka

struct InboxView: View {
    @ObservedObject var store = HubStore.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var cats = CategoryStore.shared
    @ObservedObject var links = ContactLinks.shared
    @State private var catFilter = "all"
    @State private var onlyNeeds = true
    @State private var query = ""

    var filtered: [Conversation] {
        return store.all.filter { c in
            if !store.matchesFilter(c) { return false }
            if onlyNeeds && !c.needsReply { return false }
            let q = query.trimmed.lowercased()
            if !q.isEmpty {
                if cats.isConcealed(c) { return false }
                let hay = (c.title + " " + c.lastText + " " + (c.subject ?? "") + " " + c.accountLabel).lowercased()
                if !hay.contains(q) { return false }
            }
            if catFilter == "all" { return true }
            let cid = cats.category(for: c)?.id ?? "none"
            return cid == catFilter
        }
    }

    private var toolbarRow: some View {
        HStack(spacing: 8) {
            Button(action: { store.sidebarVisible.toggle() }) { Image(systemName: "sidebar.left") }
                .buttonStyle(PlainButtonStyle())
                .help(store.sidebarVisible ? "Skryť bočný panel (⌃⌘S)" : "Zobraziť bočný panel (⌃⌘S)")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Hľadať v správach", text: $query)
                    .textFieldStyle(PlainTextFieldStyle())
                if !query.isEmpty {
                    Button(action: { query = "" }) { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                        .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.gray.opacity(0.12))
            .cornerRadius(9)
            if cats.hasLockedCategory {
                Button(action: { cats.unlocked ? cats.lock() : cats.unlock() }) {
                    Image(systemName: cats.unlocked ? "lock.open" : "lock")
                }.buttonStyle(PlainButtonStyle()).help(cats.unlocked ? "Zamknúť súkromné" : "Odomknúť súkromné")
            }
            Button(action: { store.refreshAll() }) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(PlainButtonStyle()).help("Obnoviť")
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
    }

    private var chipsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(store.filterTitle).font(.title3).bold()
                Spacer()
                Button(action: { store.runSummary(); store.pane = .summary }) {
                    Label("Prehľad", systemImage: "sparkles")
                }
            }.padding(.horizontal, 12)
            HStack(spacing: 8) {
                catPicker
                Toggle("Len čakajúce na odpoveď", isOn: $onlyNeeds).toggleStyle(CheckboxToggleStyle()).font(.caption)
                Spacer()
                if !store.hidden.isEmpty {
                    Button("Obnoviť zmazané (\(store.hidden.count))") { store.restoreHidden() }.font(.caption)
                }
            }.padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func threadRowConv(_ t: ContactThread) -> Conversation {
        var c = t.latest
        c.title = t.name
        c.unread = t.unread
        return c
    }

    private var catPicker: some View {
        Picker("", selection: $catFilter) {
            Text("Všetky kategórie").tag("all")
            ForEach(cats.categories) { c in Text(c.name).tag(c.id) }
            Text("Bez kategórie").tag("none")
        }
        .labelsHidden()
        .frame(width: 140)
    }

    @State private var listW: CGFloat = DragDivider.saved("inboxListWidth", 420)

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbarRow
                chipsRow
                if let e = store.imessageError {
                    Text(e).font(.caption).foregroundColor(.orange).padding(.horizontal, 10).padding(.bottom, 6)
                }
                if let e = store.mailError, Settings.shared.mailEnabled {
                    Text(e).font(.caption).foregroundColor(.orange).padding(.horizontal, 10).padding(.bottom, 6)
                }
                if !store.drafts.isEmpty {
                    Button(action: { store.pane = .activity }) {
                        Text("✍️ \(store.drafts.count) návrhov odpovedí čaká na schválenie")
                            .font(.caption).foregroundColor(.blue)
                    }.buttonStyle(PlainButtonStyle()).padding(.bottom, 6)
                }
                Divider()
                if filtered.isEmpty {
                    Spacer()
                    Text("Žiadne správy 🎉").foregroundColor(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                      LazyVStack(spacing: 4) {
                        if links.enabled {
                            ForEach(ContactThread.group(filtered)) { t in
                                ConversationRow(c: threadRowConv(t), selected: store.selectedID == t.id, channels: t.channels)
                                    .contentShape(Rectangle())
                                    .onTapGesture { store.selectedID = t.id }
                            }
                        } else {
                            ForEach(filtered) { c in
                                ConversationRow(c: c, selected: store.selectedID == c.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { store.selectedID = c.id }
                            }
                        }
                      }.padding(8)
                    }
                }
            }
            .frame(width: listW)
            DragDivider(width: $listW, minW: 280, maxW: 800, key: "inboxListWidth")
            Group {
            if let sel = store.selectedID, sel.hasPrefix("thread:"),
               let t = ContactThread.group(store.all).first(where: { $0.id == sel }) {
                ThreadDetail(thread: t).id(t.id)
            } else if let sel = store.selectedID, let c = store.all.first(where: { $0.id == sel }) {
                ConversationDetail(conv: c).id(c.id)
            } else {
                VStack {
                    Spacer()
                    Text("Vyber konverzáciu").foregroundColor(.secondary)
                    Spacer()
                }.frame(maxWidth: .infinity)
            }
            }
            .frame(minWidth: 320, maxWidth: .infinity)
        }
    }
}

struct ConversationRow: View {
    let c: Conversation
    let selected: Bool
    var channels: [Channel] = []
    @ObservedObject var cats = CategoryStore.shared
    @ObservedObject var settings = Settings.shared
    var isNew: Bool { return c.unread > 0 }
    var tint: Color { return settings.unreadColor(for: c.channel) }
    var concealed: Bool { return cats.isConcealed(c) }
    var shownTitle: String {
        if concealed, let cat = cats.category(for: c) { return cat.lockedLabel(for: c.title) }
        return c.title
    }
    var concealedAvatar: String {
        guard let cat = cats.category(for: c), (cat.lockedShow ?? "initials") != "none" else { return "🔒" }
        return c.title
    }
    var shownText: String {
        if concealed { return "Skrytá správa" }
        return (c.lastFromMe ? "Ty: " : "") + c.lastText
    }
    var caption: String {
        var s: String = c.channel.title
        if c.channel == .imessage {
            if c.key.hasPrefix("SMS;") { s = "SMS" } else if c.key.hasPrefix("RCS;") { s = "RCS" }
        }
        if channels.count > 1 { s = channels.map { $0.title }.joined(separator: " + ") }
        if let cat = cats.category(for: c), !concealed { s += " · " + cat.name }
        if !c.accountLabel.isEmpty { s += " · " + c.accountLabel }
        if c.isGroup { s += " · skupina" }
        return s
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(title: concealed ? concealedAvatar : c.title, channel: c.channel, active: isNew, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    HStack(spacing: 4) {
                        if concealed { Image(systemName: "lock.fill").font(.caption) }
                        Text(shownTitle).font(.headline).fontWeight(isNew ? .bold : .regular).lineLimit(1)
                    }
                    Spacer()
                    Text(Self.relative(c.lastDate)).font(.caption).foregroundColor(.secondary)
                }
                Text(caption)
                    .font(.caption).foregroundColor(isNew ? tint : Color.secondary)
                if !concealed, c.isGroup, !c.lastFromMe, let who = c.lines.last?.sender, !who.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        Text(who + ":").font(.subheadline).bold().foregroundColor(isNew ? tint : Color.secondary)
                        Text(c.lines.last?.text ?? "").font(.subheadline)
                            .foregroundColor(isNew ? Color.primary : Color.secondary).lineLimit(2)
                    }
                } else {
                    Text(shownText)
                        .font(.subheadline).foregroundColor(isNew ? Color.primary : Color.secondary).lineLimit(2)
                }
            }
            if c.unread > 0 { Badge(n: c.unread) }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isNew ? tint.opacity(selected ? 0.22 : 0.10) : (selected ? Color.accentColor.opacity(0.14) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? (isNew ? tint : Color.accentColor).opacity(0.6) : Color.clear, lineWidth: 1)
        )
        .contextMenu {
            Button("Zmazať…") { Self.confirmDelete(c) }
        }
    }

    static func confirmDelete(_ c: Conversation) {
        let a = NSAlert()
        if !c.key.hasPrefix("imap:") {
            a.messageText = "Zmazať konverzáciu z Hubu?"
            a.informativeText = "Zmizne z Message Hubu. V aplikácii \(c.channel.title) ostane – tam ju Hub zmazať nevie. Ak príde nová správa, konverzácia sa znova objaví."
            a.addButton(withTitle: "Zmazať")
            a.addButton(withTitle: "Zrušiť")
            if a.runModal() == .alertFirstButtonReturn { HubStore.shared.hide(c) }
            return
        }
        a.messageText = "Zmazať e-mail?"
        a.informativeText = "E-mail sa odstráni zo schránky \(c.accountLabel). Túto akciu nemožno vrátiť späť."
        a.alertStyle = .warning
        a.addButton(withTitle: "Zmazať")
        a.addButton(withTitle: "Zrušiť")
        if a.runModal() == .alertFirstButtonReturn { HubStore.shared.deleteMail(c) }
    }

    static func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        f.locale = Locale(identifier: "sk_SK")
        return f.localizedString(for: d, relativeTo: Date())
    }
}

struct ConversationDetail: View {
    let conv: Conversation
    var showMessages: Bool = true
    @ObservedObject var store = HubStore.shared
    @ObservedObject var cats = CategoryStore.shared
    @State private var text = ""
    @State private var busy = false
    @State private var suggesting = false
    @State private var error: String?

    private var loadTrigger: String { return conv.id + "|" + conv.lastKey }

    private var subtitle: String {
        var s: String = conv.channel.title
        if !conv.accountLabel.isEmpty { s += " · " + conv.accountLabel }
        if conv.isGroup { s += " · skupina" }
        if let subj = conv.subject { s += " · " + subj }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if cats.isConcealed(conv) {
                LockedView(category: cats.category(for: conv)?.name ?? "")
            } else {
                header
                Divider()
                if showMessages {
                    messages
                    Divider()
                }
                composer
            }
        }
        .onAppear { store.loadFull(conv) }
        .onChange(of: loadTrigger) { _ in store.loadFull(conv) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: conv.channel.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(conv.channel.color)
                .clipShape(Circle())
            Text(conv.title).font(.headline).lineLimit(1)
            Text(subtitle).font(.caption).foregroundColor(conv.channel.color).lineLimit(1)
            Spacer(minLength: 4)
            ConvActionsMenu(conv: conv)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(conv.channel.color.opacity(0.12))
    }

    private var messages: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array((store.fullThreads[conv.id] ?? conv.lines).enumerated()), id: \.offset) { _, l in
                        HStack {
                            if l.fromMe { Spacer(minLength: 60) }
                            VStack(alignment: .leading, spacing: 2) {
                                if conv.isGroup && !l.fromMe, let s = l.sender {
                                    Text(s).font(.caption).foregroundColor(.secondary)
                                }
                                if !l.attachments.isEmpty {
                                    AttachmentStrip(items: l.attachments)
                                }
                                if !l.text.isEmpty || l.attachments.isEmpty {
                                    Text(l.text)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .foregroundColor(l.fromMe ? .white : .primary)
                                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(l.fromMe ? conv.channel.color : Color.gray.opacity(0.18)))
                                }
                            }
                            if !l.fromMe { Spacer(minLength: 60) }
                        }
                    }
                    if conv.hasAttachments && conv.key.hasPrefix("imap:") {
                        MailAttachmentsBox(conv: conv)
                    }
                    if conv.channel.isWeb && store.fullThreads[conv.id] == nil {
                        Text("Načítavam celú konverzáciu… Zatiaľ je zobrazený len náhľad z/zo zoznamu. Prílohy, obrázky a videá nájdeš aj priamo v paneli \(conv.channel.title).")
                            .font(.caption).foregroundColor(.secondary).padding(.top, 6)
                    } else if false {
                        Text("Zobrazený je len náhľad poslednej správy. Prílohy, obrázky a videá nájdeš priamo v paneli \(conv.channel.title).")
                            .font(.caption).foregroundColor(.secondary).padding(.top, 6)
                    }
                }.padding(12)
            }
    }

    private var composer: some View {
            VStack(alignment: .leading, spacing: 6) {
                if let d = store.draft(for: conv.id) {
                    HStack(alignment: .top) {
                        Text("✍️ Návrh AI: " + d.text).font(.callout)
                        Spacer()
                        Button("Použiť") { text = d.text; store.discardDraft(d.id) }
                        Button("Zahodiť") { store.discardDraft(d.id) }
                    }
                    .padding(8)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(8)
                }
                HStack(spacing: 5) {
                    Image(systemName: conv.channel.symbol)
                    Text("Odpisuješ cez \(conv.channel.title) → \(conv.title)").font(.caption).bold().lineLimit(1)
                }
                .foregroundColor(conv.channel.color)
                TextEditor(text: $text)
                    .font(.body)
                    .frame(minHeight: 48, maxHeight: showMessages ? 64 : .infinity)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(NSColor.textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(conv.channel.color.opacity(0.6), lineWidth: 1.2))
                HStack {
                    Button(action: suggest) {
                        Text(suggesting ? "Premýšľam…" : "✨ Navrhni odpoveď")
                    }.disabled(suggesting)
                    Button(action: { NSApp.sendAction(#selector(NSApplication.orderFrontCharacterPalette(_:)), to: nil, from: nil) }) {
                        Text("😊")
                    }
                    .help("Vložiť emoji (⌃⌘Medzerník)")
                    if let e = error { Text(e).font(.caption).foregroundColor(.red).lineLimit(2) }
                    Spacer()
                    Button(action: send) { Text(busy ? "Odosielam…" : "Odoslať cez \(conv.channel.title)") }
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(busy || text.trimmed.isEmpty)
                }
            }.padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func suggest() {
        suggesting = true
        error = nil
        store.suggest(conv) { res in
            suggesting = false
            switch res {
            case .success(let t): text = t
            case .failure(let e): error = e.localizedDescription
            }
        }
    }

    private func send() {
        busy = true
        error = nil
        let t = text.trimmed
        store.sendManual(conv, t) { res in
            busy = false
            switch res {
            case .success: text = ""
            case .failure(let e): error = e.localizedDescription
            }
        }
    }
}

// MARK: - AI súhrn

struct SummaryView: View {
    @ObservedObject var store = HubStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Komu mám odpovedať").font(.title2).bold()
                Spacer()
                Button(action: { store.runSummary() }) {
                    Text(store.summaryBusy ? "Analyzujem…" : "✨ Zhrň, čo mám odpovedať")
                }.disabled(store.summaryBusy)
            }
            if let e = store.summaryError { Text(e).foregroundColor(.red) }
            if let s = store.summary {
                Text(s.overview).font(.body)
                Text("Aktualizované " + ConversationRow.relative(s.date)).font(.caption).foregroundColor(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(s.items) { item in SummaryCard(item: item) }
                    }
                }
            } else if !store.summaryBusy {
                Text("Klikni na tlačidlo – AI prejde všetky správy, na ktoré čakáš s odpoveďou, a povie ti, komu čo odpísať.")
                    .foregroundColor(.secondary)
                Spacer()
            }
            if store.summaryBusy { ProgressView() }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SummaryCard: View {
    let item: SummaryItem
    @ObservedObject var store = HubStore.shared

    var prio: (String, Color) {
        switch item.priority {
        case 1: return ("Urgentné", Color.red)
        case 2: return ("Dnes", Color.orange)
        default: return ("Neskôr", Color.gray)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(prio.0).font(.caption).bold().foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(prio.1).cornerRadius(4)
                Image(systemName: item.channel.symbol).foregroundColor(item.channel.color)
                Text(item.title).font(.headline)
                Spacer()
            }
            Text(item.what)
            if !item.suggested.trimmed.isEmpty {
                Text("Návrh: " + item.suggested).font(.callout).foregroundColor(.secondary)
            }
            HStack {
                Button("Otvoriť") { store.open(item.convID) }
                if !item.suggested.trimmed.isEmpty {
                    Button("Použiť návrh") { store.useSuggestion(item) }
                }
                Spacer()
                Button("Ignorovať") { store.ignoreSummaryItem(item) }
                    .help("Odstráni správu z prehľadu. Vráti sa až s novou správou.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.gray.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Aktivita a návrhy

struct ActivityView: View {
    @ObservedObject var store = HubStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Návrhy na schválenie").font(.title2).bold()
                if store.drafts.isEmpty {
                    Text("Žiadne návrhy.").foregroundColor(.secondary)
                }
                ForEach(store.drafts) { d in DraftRow(draft: d) }
                Divider().padding(.vertical, 6)
                Text("História aktivity").font(.title2).bold()
                if store.activity.isEmpty {
                    Text("Zatiaľ nič.").foregroundColor(.secondary)
                }
                ForEach(store.activity) { a in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: a.kind.symbol).foregroundColor(a.kind.color).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("\(a.channel.title) · \(a.title)").font(.headline)
                                Text(ConversationRow.relative(a.date)).font(.caption).foregroundColor(.secondary)
                            }
                            Text(a.text).font(.callout).foregroundColor(.secondary)
                        }
                    }
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DraftRow: View {
    let draft: Draft
    @ObservedObject var store = HubStore.shared
    @State private var text: String = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: draft.conv.channel.symbol).foregroundColor(draft.conv.channel.color)
                Text(draft.conv.title).font(.headline)
                Spacer()
                Button("Otvoriť") { store.open(draft.conv.id) }
            }
            Text("Posledná správa: " + draft.conv.lastText.clipped(160)).font(.caption).foregroundColor(.secondary)
            TextEditor(text: $text)
                .frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.4)))
            HStack {
                Button(busy ? "Odosielam…" : "Odoslať") {
                    busy = true
                    error = nil
                    store.sendDraft(draft, text: text.trimmed) { res in
                        busy = false
                        if case .failure(let e) = res { error = e.localizedDescription }
                    }
                }.disabled(busy || text.trimmed.isEmpty)
                Button("Zahodiť") { store.discardDraft(draft.id) }
                if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.gray.opacity(0.18), lineWidth: 1))
        .onAppear { text = draft.text }
    }
}

// MARK: - Nastavenia

enum SettingsPage: String, CaseIterable, Identifiable {
    case ai, replies, channels, appearance, mail, categories, threads, updates, permissions
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ai: return "AI a kľúč"
        case .replies: return "Automatické odpovede"
        case .channels: return "Kanály a notifikácie"
        case .appearance: return "Vzhľad"
        case .mail: return "E-mailové účty"
        case .categories: return "Kategórie kontaktov"
        case .threads: return "Vlákna podľa kontaktu"
        case .updates: return "Aktualizácie"
        case .permissions: return "Oprávnenia macOS"
        }
    }
    var symbol: String {
        switch self {
        case .ai: return "sparkles"
        case .replies: return "arrowshape.turn.up.left.fill"
        case .channels: return "bubble.left.and.bubble.right.fill"
        case .appearance: return "circle.lefthalf.fill"
        case .mail: return "envelope.fill"
        case .categories: return "tag.fill"
        case .threads: return "person.2.fill"
        case .updates: return "arrow.down.circle.fill"
        case .permissions: return "lock.shield.fill"
        }
    }
    var intro: String {
        switch self {
        case .ai: return "Ktorá AI číta tvoje správy, píše návrhy odpovedí a robí prehľad. Kľúč je uložený v Kľúčenke macOS."
        case .replies: return "Kedy a ako smie AI odpovedať za teba. Nič sa neodošle bez tvojho súhlasu, pokiaľ nezapneš režim „Odpovedať automaticky“."
        case .channels: return "Ktoré aplikácie Hub zobrazuje a kedy ťa upozorní. Vypnutý kanál zmizne z menu aj z počtu neprečítaných."
        case .appearance: return "Svetlý alebo tmavý režim a rozloženie okna."
        case .mail: return "Pošta, ktorú Hub číta a cez ktorú odpovedá. Môžeš pridať ľubovoľný počet účtov."
        case .categories: return "Zaraď kontakty do skupín (napr. Pracovné, Osobné). Každá skupina môže mať vlastné pravidlá pre AI a súkromie."
        case .threads: return "Spojí správy od toho istého človeka z rôznych aplikácií do jednej konverzácie."
        case .updates: return "Hub si nové verzie sťahuje z GitHubu. Tvoje nastavenia a prihlásenia ostávajú zachované."
        case .permissions: return "Povolenia, ktoré macOS vyžaduje, aby Hub videl a posielal správy. Tlačidlá otvoria príslušné miesto v Systémových nastaveniach."
        }
    }
}

struct Hint: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Jedna voľba: ovládací prvok + vysvetlenie, čo robí.
struct SettingRow<Content: View>: View {
    let hint: String
    let content: Content
    init(_ hint: String, @ViewBuilder content: () -> Content) {
        self.hint = hint
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content
            Hint(hint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(NSColor.controlBackgroundColor)))
    }
}

struct SettingsView: View {
    @ObservedObject var s = Settings.shared
    @State private var page: SettingsPage = .ai
    @State private var models: [String] = []
    @State private var testResult = ""
    @State private var testing = false
    @State private var mailTest = ""

    @State private var setW: CGFloat = DragDivider.saved("settingsListWidth", 230)

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Nastavenia").font(.title2).bold().padding(.bottom, 8).padding(.leading, 6)
                ForEach(SettingsPage.allCases) { p in
                    Button(action: { page = p }) {
                        HStack(spacing: 8) {
                            Image(systemName: p.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(page == p ? Color.accentColor : Color.gray.opacity(0.55)))
                            Text(p.title).fontWeight(page == p ? .semibold : .regular).foregroundColor(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(page == p ? Color.accentColor.opacity(0.18) : Color.clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(PlainButtonStyle())
                }
                Spacer()
            }
            .padding(12)
            .frame(width: setW)
            .background(Color(NSColor.windowBackgroundColor))
            DragDivider(width: $setW, minW: 180, maxW: 360, key: "settingsListWidth")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: page.symbol).font(.title).foregroundColor(.accentColor)
                        Text(page.title).font(.title).bold()
                    }
                    Text(page.intro).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    pageContent
                }
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .ai: aiPage
        case .replies: repliesPage
        case .channels: channelsPage
        case .appearance: appearancePage
        case .mail: MailAccountsBox()
        case .categories: CategoriesBox()
        case .threads: ThreadsBox()
        case .updates: UpdateBox()
        case .permissions: permissionsPage
        }
    }

    private var aiPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Služba, ktorá spracúva správy. Groq je prednastavený a rýchly; OpenAI, OpenRouter alebo Mistral použiješ s vlastným kľúčom. „Vlastný“ = ľubovoľné OpenAI-kompatibilné API.") {
                AIProviderRow()
            }
            SettingRow("Prístupový kľúč k zvolenej službe. Ak je prázdny, použije sa prednastavený kľúč. Ukladá sa do Kľúčenky macOS.") {
                SecureField("API kľúč", text: $s.groqKey)
            }
            SettingRow("Konkrétny jazykový model. Väčší model píše lepšie, menší je rýchlejší. „Načítať modely“ ukáže, čo služba ponúka.") {
                HStack {
                    TextField("Model", text: $s.model)
                    Button("Načítať modely") {
                        GroqClient.shared.listModels { r in
                            DispatchQueue.main.async {
                                if case .success(let m) = r { models = m } else { testResult = "Zoznam modelov sa nepodarilo načítať." }
                            }
                        }
                    }
                    if !models.isEmpty {
                        Picker("", selection: $s.model) {
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 220)
                    }
                }
            }
            SettingRow("Pošle AI krátku skúšobnú otázku a ukáže, či kľúč, adresa aj model fungujú.") {
                HStack {
                    Button(testing ? "Testujem…" : "Otestovať spojenie") {
                        testing = true
                        GroqClient.shared.chat(system: "Odpovedz jedným slovom.", user: "Povedz: funguje", json: false, temperature: 0) { r in
                            DispatchQueue.main.async {
                                testing = false
                                switch r {
                                case .success(let t): testResult = "✅ " + t.trimmed
                                case .failure(let e): testResult = "❌ " + e.localizedDescription
                                }
                            }
                        }
                    }.disabled(testing)
                    Text(testResult).font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    private var repliesPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Pokyny pre AI, ako má písať za teba: tón, oslovenie, dĺžka, čo nesmie sľubovať. Platí pre všetky odpovede; kategórie kontaktov môžu pridať vlastné pokyny.") {
                TextEditor(text: $s.template)
                    .font(.body)
                    .frame(height: 130)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.4)))
            }
            SettingRow("Pre každú aplikáciu: „Vypnuté“ = AI sa správ nedotkne. „Navrhnúť“ = AI pripraví návrh, ty ho schváliš. „Odpovedať automaticky“ = AI odošle sama. Kategória kontaktu môže toto nastavenie prepísať.") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Channel.allCases) { ch in
                        HStack {
                            Image(systemName: ch.symbol).foregroundColor(ch.color).frame(width: 20)
                            Text(ch.title).frame(width: 90, alignment: .leading)
                            Picker("", selection: Binding(get: { s.mode(ch) }, set: { s.setMode($0, for: ch) })) {
                                ForEach(AutoMode.allCases) { m in Text(m.title).tag(m) }
                            }.labelsHidden().frame(width: 240)
                        }
                    }
                }
            }
            Group {
                SettingRow("Ak niečo vyplníš, AI odpovie len týmto kontaktom (meno, číslo alebo e-mail, oddelené čiarkou). Prázdne = všetkým.") {
                    TextField("napr. Mama, +4219, ján", text: $s.allowList)
                }
                SettingRow("Týmto kontaktom AI nikdy neodpovie, ani návrhom.") {
                    TextField("napr. šéf, banka", text: $s.blockList)
                }
                SettingRow("Na koniec automaticky odoslanej správy pridá tento text, aby druhá strana vedela, že odpovedala AI.") {
                    VStack(alignment: .leading) {
                        Toggle("Označovať automatické odpovede", isOn: $s.markAuto)
                        TextField("Označenie", text: $s.autoSignature).disabled(!s.markAuto)
                    }
                }
                SettingRow("Koľko sekúnd počkať pred automatickým odoslaním. Medzitým môžeš odpovedať sám a AI odpoveď zruší.") {
                    Stepper("Oneskorenie: \(s.autoDelay) s", value: $s.autoDelay, in: 0...120)
                }
                SettingRow("Poistka proti zacykleniu: najviac toľko automatických odpovedí jednému kontaktu za hodinu. Skupinové chaty a newslettery sa neodpisujú nikdy.") {
                    Stepper("Max. za hodinu: \(s.maxAutoPerHour)", value: $s.maxAutoPerHour, in: 1...20)
                }
            }
        }
    }

    private var channelsPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Zapnuté aplikácie sa zobrazia v ľavom menu a ich správy v schránke. Zmena platí hneď.") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Channel.allCases) { ch in
                        Toggle(isOn: Binding(get: { s.isEnabled(ch) }, set: { HubStore.shared.setEnabled(ch, $0) })) {
                            HStack {
                                Image(systemName: ch.symbol).foregroundColor(ch.color)
                                Text(ch.title)
                            }
                        }
                    }
                }
            }
            SettingRow("Systémové upozornenie pri novej správe. Pri kontaktoch v zamknutej kategórii sa nezobrazí meno ani text.") {
                Toggle("Zobrazovať notifikácie", isOn: $s.notificationsEnabled)
            }
            SettingRow("Ako často Hub pozerá nové správy v iMessage, SMS a e-maile. Kratší čas = rýchlejšie, ale viac práce pre Mac.") {
                Stepper("Kontrola každých \(s.pollSeconds) s", value: $s.pollSeconds, in: 5...120, step: 5)
            }
            SettingRow("Over, či Hub vidí poštu z aplikácie Mail (ak ju používaš popri IMAP účtoch).") {
                HStack {
                    Button("Otestovať Apple Mail") {
                        mailTest = "Testujem…"
                        HubStore.shared.testMail { mailTest = $0 }
                    }
                    Text(mailTest).font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Svetlý a tmavý režim appky. „Podľa systému“ sa riadi nastavením macOS (mení sa aj automaticky podľa dennej doby).") {
                Picker("", selection: $s.appearance) {
                    Text("Podľa systému").tag("system")
                    Text("Svetlý").tag("light")
                    Text("Tmavý").tag("dark")
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
                .frame(width: 340)
            }
            SettingRow("Neprečítané správy majú farebné pozadie, tučný názov a farebný avatar. Po otvorení sa farba stratí a ostane len bežný akcent systému. Tu vyberieš farbu zvýraznenia.") {
                Picker("", selection: $s.unreadColorName) {
                    Text("Podľa kanála").tag("channel")
                    Text("Modrá").tag("blue")
                    Text("Červená").tag("red")
                    Text("Oranžová").tag("orange")
                    Text("Zelená").tag("green")
                    Text("Tyrkysová").tag("teal")
                    Text("Fialová").tag("purple")
                    Text("Ružová").tag("pink")
                }
                .labelsHidden()
                .frame(width: 200)
            }
            SettingRow("Číta celé nové správy z WhatsAppu, Messengera a Telegramu na pozadí (vrátane mena odosielateľa v skupine a fotiek), takže ich uvidíš priamo v zozname. Appka na to otvorí chat vo webovom paneli, takže ho služba môže označiť ako prečítaný.") {
                Toggle("Čítať celé správy z webových kanálov", isOn: $s.deepReadWeb)
            }
            SettingRow("Ľavý panel zúžiš ťahaním za jeho pravý okraj. Keď je dosť úzky, ukáže len ikony (názov zobrazí po nastavení myši nad ikonu). Celý sa skryje cez ⌃⌘S.") {
                Text("Ťahaním zmeníš aj šírku zoznamu správ.").font(.callout)
            }
        }
    }

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingRow("Potrebné na čítanie iMessage a SMS (databáza aplikácie Správy). Pridaj Message Hub do zoznamu a zapni ho.") {
                link("Plný prístup na disk", "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
            }
            SettingRow("Potrebné na odosielanie cez Správy a čítanie aplikácie Mail. macOS sa spýta pri prvom použití.") {
                link("Automatizácia", "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
            }
            SettingRow("Aby Hub ukazoval mená namiesto čísel a adries.") {
                link("Kontakty", "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
            }
            SettingRow("Aby Hub mohol zobrazovať upozornenia a počet na ikone v Docku.") {
                link("Notifikácie", "x-apple.systempreferences:com.apple.preference.notifications")
            }
        }
    }

    private func link(_ title: String, _ url: String) -> some View {
        Button(title) {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        }
    }
}

// MARK: - Aktualizácie

struct UpdateBanner: View {
    @ObservedObject var u = Updater.shared
    var body: some View {
        if let v = u.availableVersion {
            Button(action: { u.install() }) {
                Text(u.busy ? u.status : "⬆️ Aktualizovať na \(v)")
                    .font(.caption).bold().foregroundColor(.white)
                    .padding(6).frame(maxWidth: .infinity)
                    .background(Color.accentColor).cornerRadius(6)
            }.buttonStyle(PlainButtonStyle()).disabled(u.busy)
        }
    }
}

struct UpdateBox: View {
    @ObservedObject var u = Updater.shared
    @ObservedObject var s = Settings.shared
    var body: some View {
        GroupBox(label: Text("Aktualizácie").font(.headline)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Verzia \(u.currentVersion). Nové verzie sa berú z GitHub Releases (\(Updater.repo)).")
                    .font(.caption).foregroundColor(.secondary)
                Toggle("Automaticky inštalovať nové verzie a reštartovať", isOn: $s.autoInstallUpdates)
                HStack {
                    Button("Skontrolovať teraz") { u.check(manual: true) }.disabled(u.busy)
                    if u.availableVersion != nil { Button("Nainštalovať") { u.install() }.disabled(u.busy) }
                    Text(u.status).font(.caption).foregroundColor(.secondary)
                }
            }.padding(6)
        }
    }
}

// MARK: - E-mailové účty (IMAP)

struct MailAccountsBox: View {
    @ObservedObject var store = AccountStore.shared
    @ObservedObject var s = Settings.shared
    @State private var adding = false

    var body: some View {
        GroupBox(label: Text("E-mailové účty (IMAP)").font(.headline)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pridaj ľubovoľný počet účtov. Appka sa pripojí priamo na poštový server, nepotrebuje Apple Mail. Heslá sa ukladajú do Kľúčenky.")
                    .font(.caption).foregroundColor(.secondary)
                ForEach(store.accounts) { a in MailAccountRow(account: a) }
                if store.accounts.isEmpty { Text("Zatiaľ žiadny účet.").foregroundColor(.secondary) }
                if adding {
                    AddMailAccountForm(done: { adding = false })
                } else {
                    Button("Pridať e-mailový účet") { adding = true }
                }
                Divider()
                Toggle("Čítať aj z Apple Mail (účty nastavené v aplikácii Mail)", isOn: $s.appleMailEnabled)
            }.padding(6)
        }
    }
}

struct MailAccountRow: View {
    let account: MailAccount
    @ObservedObject var store = AccountStore.shared
    @State private var result = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: Binding(get: { account.enabled }, set: { store.setEnabled(account.id, $0); HubStore.shared.refreshMail() })) {
                    Text(account.email)
                }
                Spacer()
                Button(busy ? "Testujem…" : "Test") {
                    busy = true
                    let a = account
                    DispatchQueue.global().async {
                        let r = ImapService.shared.test(account: a, password: Keychain.get(a.id) ?? "")
                        DispatchQueue.main.async {
                            busy = false
                            switch r {
                            case .success(let n): result = "✅ Prihlásenie funguje, neprečítaných: \(n)"
                            case .failure(let e): result = "❌ " + e.localizedDescription
                            }
                        }
                    }
                }.disabled(busy)
                Button("Odstrániť") { store.remove(account.id); HubStore.shared.refreshMail() }
            }
            if !result.isEmpty { Text(result).font(.caption).foregroundColor(.secondary) }
        }
    }
}

struct AddMailAccountForm: View {
    let done: () -> Void
    @ObservedObject var store = AccountStore.shared
    @State private var preset = 0
    @State private var email = ""
    @State private var username = ""
    @State private var password = ""
    @State private var imapHost = ""
    @State private var imapPort = "993"
    @State private var smtpHost = ""
    @State private var smtpPort = "465"
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Poskytovateľ", selection: $preset) {
                ForEach(0..<MailPreset.all.count, id: \.self) { Text(MailPreset.all[$0].name).tag($0) }
            }
            .onChange(of: preset) { i in
                let p = MailPreset.all[i]
                imapHost = p.imapHost
                imapPort = String(p.imapPort)
                smtpHost = p.smtpHost
                smtpPort = String(p.smtpPort)
            }
            Text(MailPreset.all[preset].note).font(.caption).foregroundColor(.secondary)
            TextField("E-mailová adresa", text: $email)
            TextField("Používateľské meno (prázdne = adresa)", text: $username)
            SecureField("Heslo / heslo aplikácie", text: $password)
            HStack {
                TextField("IMAP server", text: $imapHost)
                TextField("Port", text: $imapPort).frame(width: 60)
            }
            HStack {
                TextField("SMTP server", text: $smtpHost)
                TextField("Port", text: $smtpPort).frame(width: 60)
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundColor(.red) }
            HStack {
                Button("Pridať") { add() }
                Button("Zrušiť") { done() }
            }
        }
        .padding(8)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
    }

    private func add() {
        let mail = email.trimmed
        guard mail.contains("@"), !password.isEmpty, !imapHost.trimmed.isEmpty, !smtpHost.trimmed.isEmpty,
              let ip = Int(imapPort), let sp = Int(smtpPort) else {
            error = "Vyplň adresu, heslo a údaje servera."
            return
        }
        let acc = MailAccount(id: UUID().uuidString, email: mail,
                              username: username.trimmed.isEmpty ? mail : username.trimmed,
                              imapHost: imapHost.trimmed, imapPort: ip,
                              smtpHost: smtpHost.trimmed, smtpPort: sp, enabled: true)
        store.add(acc, password: password)
        Settings.shared.mailEnabled = true
        HubStore.shared.refreshMail()
        done()
    }
}

// MARK: - Moderné prvky

struct FilterChip: View {
    let title: String
    let symbol: String
    let color: Color
    let count: Int
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(on ? Color.white.opacity(0.3) : color.opacity(0.2))
                        .clipShape(Capsule())
                }
            }
            .foregroundColor(on ? .white : color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(on ? color : color.opacity(0.10)))
        }
        .buttonStyle(PlainButtonStyle())
    }
}

/// Kruh s iniciálami kontaktu a malou ikonou kanála.
struct Avatar: View {
    let title: String
    let channel: Channel
    let active: Bool
    var tint: Color? = nil

    private var initials: String {
        if title == "🔒" { return title }
        let parts = title.split(separator: " ").prefix(2)
        let s = parts.compactMap { $0.first }.map { String($0) }.joined().uppercased()
        return s.isEmpty ? "?" : s
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if title == "🔒" {
                    Image(systemName: "lock.fill").font(.system(size: 14, weight: .semibold))
                } else {
                    Text(initials).font(.system(size: 13, weight: .semibold))
                }
            }
                .foregroundColor(active ? .white : .primary)
                .frame(width: 38, height: 38)
                .background(Circle().fill(active ? (tint ?? channel.color) : Color.gray.opacity(0.2)))
            Image(systemName: channel.symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(channel.color))
                .overlay(Circle().stroke(Color(NSColor.windowBackgroundColor), lineWidth: 2))
                .offset(x: 3, y: 3)
        }
    }
}

// MARK: - Vlákna podľa kontaktu

struct MergeMenu: View {
    let conv: Conversation
    @ObservedObject var store = HubStore.shared
    @ObservedObject var links = ContactLinks.shared

    private var names: [String] {
        let me = links.canonical(conv).lowercased()
        var seen = Set<String>()
        var out: [String] = []
        for c in store.all where !c.isGroup {
            let n = links.canonical(c)
            if n.lowercased() == me || seen.contains(n.lowercased()) { continue }
            seen.insert(n.lowercased())
            out.append(n)
        }
        return Array(out.sorted().prefix(60))
    }

    var body: some View {
        Menu {
            if links.isLinked(conv) {
                Button("Oddeliť od „\(links.canonical(conv))“") { links.unlink(links.alias(conv)) }
            }
            ForEach(names, id: \.self) { n in
                Button(n) { links.link(conv, to: n) }
            }
        } label: {
            Image(systemName: "person.2")
        }
        .frame(width: 44)
        .help("Zlúčiť tento kontakt s iným do jedného vlákna")
    }
}

struct ThreadDetail: View {
    let thread: ContactThread
    @ObservedObject var store = HubStore.shared
    @ObservedObject var cats = CategoryStore.shared
    @State private var replyID: String = ""

    private struct Item: Identifiable {
        let id: Int
        let line: ChatLine
        let channel: Channel
        let date: Date
    }

    private var items: [Item] {
        var out: [(ChatLine, Channel, Date)] = []
        for c in thread.convs {
            for l in c.lines { out.append((l, c.channel, l.date ?? c.lastDate)) }
        }
        out.sort { $0.2 < $1.2 }
        return out.suffix(80).enumerated().map { Item(id: $0.offset, line: $0.element.0, channel: $0.element.1, date: $0.element.2) }
    }

    private var replyConv: Conversation {
        return thread.convs.first { $0.id == replyID } ?? thread.convs.first { !$0.lastFromMe } ?? thread.latest
    }

    var body: some View {
        VStack(spacing: 0) {
            if thread.convs.contains(where: { cats.isConcealed($0) }) {
                LockedView(category: cats.category(for: thread.latest)?.name ?? "")
            } else {
                timeline
                Divider()
                replyPicker
                ConversationDetail(conv: replyConv, showMessages: false).id(replyConv.id)
                    .frame(height: 300)
            }
        }
    }

    private var timeline: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(thread.name).font(.title3).bold().padding(.bottom, 4)
                ForEach(items) { it in
                    HStack(alignment: .bottom, spacing: 6) {
                        if it.line.fromMe { Spacer(minLength: 60) }
                        if !it.line.fromMe {
                            Image(systemName: it.channel.symbol).font(.caption).foregroundColor(it.channel.color)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            if !it.line.attachments.isEmpty { AttachmentStrip(items: it.line.attachments) }
                            if !it.line.text.isEmpty || it.line.attachments.isEmpty {
                                Text(it.line.text)
                                    .padding(8)
                                    .foregroundColor(it.line.fromMe ? .white : .primary)
                                    .background(it.line.fromMe ? it.channel.color : Color.gray.opacity(0.2))
                                    .cornerRadius(10)
                            }
                        }
                        if it.line.fromMe {
                            Image(systemName: it.channel.symbol).font(.caption).foregroundColor(it.channel.color)
                        }
                        if !it.line.fromMe { Spacer(minLength: 60) }
                    }
                }
            }.padding(12)
        }
    }

    private var replyPicker: some View {
        HStack {
            Text("Odpovedať cez:").font(.callout)
            Picker("", selection: Binding(get: { replyConv.id }, set: { replyID = $0 })) {
                ForEach(thread.convs) { c in
                    Text(c.channel.title + (c.accountLabel.isEmpty ? "" : " · " + c.accountLabel)).tag(c.id)
                }
            }
            .labelsHidden()
            .frame(width: 260)
            Spacer()
        }.padding(.horizontal, 12).padding(.top, 8)
    }
}

struct ThreadsBox: View {
    @ObservedObject var links = ContactLinks.shared

    var body: some View {
        GroupBox(label: Text("Vlákna podľa kontaktu").font(.headline)) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Zlučovať správy od rovnakého kontaktu do jedného vlákna", isOn: $links.enabled)
                Text("Automaticky sa zlúčia kanály s rovnakým menom (z Kontaktov). Iné mená prepojíš v konverzácii tlačidlom s dvoma postavami.")
                    .font(.caption).foregroundColor(.secondary)
                ForEach(links.links.keys.sorted(), id: \.self) { k in
                    HStack {
                        Text(k).foregroundColor(.secondary)
                        Image(systemName: "arrow.right")
                        Text(links.links[k] ?? "")
                        Spacer()
                        Button("Oddeliť") { links.unlink(k) }
                    }
                }
            }.padding(6)
        }
    }
}

struct AIProviderRow: View {
    @ObservedObject var s = Settings.shared
    static let presets: [(String, String, String)] = [
        ("Groq", "https://api.groq.com/openai/v1", "llama-3.3-70b-versatile"),
        ("OpenAI", "https://api.openai.com/v1", "gpt-4o-mini"),
        ("OpenRouter", "https://openrouter.ai/api/v1", "meta-llama/llama-3.3-70b-instruct"),
        ("Mistral", "https://api.mistral.ai/v1", "mistral-small-latest")
    ]

    var body: some View {
        HStack {
            Picker("Poskytovateľ", selection: Binding(get: {
                Self.presets.first { $0.1 == s.aiBaseURL }?.1 ?? "custom"
            }, set: { url in
                if let p = Self.presets.first(where: { $0.1 == url }) {
                    s.aiBaseURL = p.1
                    s.model = p.2
                }
            })) {
                ForEach(Self.presets, id: \.1) { p in Text(p.0).tag(p.1) }
                Text("Vlastný").tag("custom")
            }.frame(width: 240)
            TextField("Adresa API", text: $s.aiBaseURL)
        }
    }
}

/// Presúvanie kanálov v ľavom menu ťahaním.
struct ChannelDropDelegate: DropDelegate {
    let target: Channel
    let visible: [Channel]
    @Binding var dragging: Channel?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target,
              let from = visible.firstIndex(of: d), let to = visible.firstIndex(of: target) else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            HubStore.shared.moveChannels(visible: visible, from: IndexSet(integer: from), to: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { return DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - Prílohy

/// Obrázky ako náhľady, videá a súbory ako klikateľné štítky. Klik otvorí súbor v predvolenej appke.
struct AttachmentStrip: View {
    let items: [Attachment]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.path) { a in
                AttachmentItem(a: a)
            }
        }
    }
}

struct AttachmentItem: View {
    let a: Attachment
    @State private var image: NSImage?

    private var exists: Bool { return FileManager.default.fileExists(atPath: a.path) }

    var body: some View {
        Group {
            if a.isImage, let img = image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 260, maxHeight: 260)
                    .cornerRadius(10)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: a.isVideo ? "play.rectangle.fill" : (a.isImage ? "photo" : "doc.fill"))
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name).lineLimit(1)
                        Text(exists ? (a.isVideo ? "Video · klikni na prehranie" : "Klikni na otvorenie") : "Súbor nie je na tomto Macu (ešte sa nestiahol)")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(8)
                .frame(maxWidth: 280, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.15)))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .contextMenu {
            Button("Otvoriť") { open() }
            Button("Ukázať vo Finderi") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.path)]) }
            Button("Uložiť do Stiahnutých") { saveToDownloads() }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard a.isImage, image == nil, exists else { return }
        let p = a.path
        DispatchQueue.global(qos: .utility).async {
            let img = NSImage(contentsOfFile: p)
            DispatchQueue.main.async { image = img }
        }
    }

    private func open() {
        guard exists else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: a.path))
    }

    private func saveToDownloads() {
        let dst = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").appendingPathComponent(a.name)
        try? FileManager.default.copyItem(at: URL(fileURLWithPath: a.path), to: dst)
        NSWorkspace.shared.activateFileViewerSelecting([dst])
    }
}

/// E-mail s prílohami: stiahne ich na požiadanie a zobrazí.
struct MailAttachmentsBox: View {
    let conv: Conversation
    @ObservedObject var store = HubStore.shared
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let list = store.mailAttachments[conv.id] {
                AttachmentStrip(items: list)
            } else {
                Button(action: download) {
                    Label(busy ? "Sťahujem prílohy…" : "Stiahnuť prílohy", systemImage: "paperclip")
                }.disabled(busy)
                if !error.isEmpty { Text(error).font(.caption).foregroundColor(.red) }
            }
        }.padding(.top, 6)
    }

    private func download() {
        busy = true
        error = ""
        let c = conv
        DispatchQueue.global(qos: .userInitiated).async {
            let r = ImapService.shared.downloadAttachments(conv: c)
            DispatchQueue.main.async {
                busy = false
                switch r {
                case .success(let list): store.mailAttachments[c.id] = list
                case .failure(let e): error = e.localizedDescription
                }
            }
        }
    }
}

// MARK: - Meniteľná šírka stĺpcov

/// Deliaca čiara, ktorú možno ťahať. Šírka sa uloží a nezmení sa pri prepínaní správ.
struct DragDivider: View {
    @Binding var width: CGFloat
    let minW: CGFloat
    let maxW: CGFloat
    let key: String
    @State private var start: CGFloat?

    static func saved(_ key: String, _ def: CGFloat) -> CGFloat {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? CGFloat(v) : def
    }

    var body: some View {
        Rectangle()
            .fill(Color(NSColor.separatorColor))
            .frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        if start == nil { start = width }
                        width = min(maxW, max(minW, (start ?? width) + v.translation.width))
                    }
                    .onEnded { _ in
                        start = nil
                        UserDefaults.standard.set(Double(width), forKey: key)
                    }
            )
    }
}


/// Všetky akcie konverzácie v jednom hamburgerovom menu.
struct ConvActionsMenu: View {
    let conv: Conversation
    @ObservedObject var store = HubStore.shared
    @ObservedObject var cats = CategoryStore.shared
    @ObservedObject var links = ContactLinks.shared

    private var names: [String] {
        let me = links.canonical(conv).lowercased()
        var seen = Set<String>()
        var out: [String] = []
        for c in store.all where !c.isGroup {
            let n = links.canonical(c)
            if n.lowercased() == me || seen.contains(n.lowercased()) { continue }
            seen.insert(n.lowercased())
            out.append(n)
        }
        return Array(out.sorted().prefix(60))
    }

    var body: some View {
        Menu {
            Menu("Kategória: " + (cats.category(for: conv)?.name ?? "žiadna")) {
                Button("Bez kategórie") { cats.assign(conv, to: nil) }
                ForEach(cats.categories) { cat in
                    Button(cat.name + (cat.locked ? " (zamknuté)" : "")) { cats.assign(conv, to: cat.id) }
                }
            }
            Menu("Zlúčiť do vlákna s…") {
                if links.isLinked(conv) {
                    Button("Oddeliť od „\(links.canonical(conv))“") { links.unlink(links.alias(conv)) }
                }
                ForEach(names, id: \.self) { n in
                    Button(n) { links.link(conv, to: n) }
                }
            }
            if conv.channel.isWeb {
                Button("Otvoriť v \(conv.channel.title)") {
                    store.pane = store.paneFor(conv.channel) ?? .inbox
                    store.webChannels[conv.channel]?.openChat(name: conv.target) { _ in }
                }
            }
            Divider()
            Button(conv.key.hasPrefix("imap:") ? "Zmazať e-mail zo schránky…" : "Zmazať z Hubu…") {
                ConversationRow.confirmDelete(conv)
            }
        } label: {
            Image(systemName: "line.horizontal.3")
        }
        .menuStyle(BorderlessButtonMenuStyle())
        .frame(width: 34)
        .help("Kategória, zlúčenie kontaktov, zmazanie")
    }
}
