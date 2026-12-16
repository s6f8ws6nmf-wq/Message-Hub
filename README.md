# Message Hub

Jedna aplikácia pre macOS (**Big Sur 11+**), ktorá zhromažďuje **iMessage, WhatsApp, Messenger a e-maily** na jednom mieste – v štýle BlackBerry Hub. K tomu AI cez **Groq**, ktorá:

- ✨ zhrnie, **komu máš čo odpovedať** (priorita, stručný návrh odpovede),
- ✍️ navrhne alebo (voliteľne) **automaticky odošle odpoveď za teba** podľa tvojej šablóny.

## Funkcie

| | |
|---|---|
| **Jednotná schránka** | iMessage + WhatsApp + Messenger + Apple Mail, filter „čakajú na odpoveď“ |
| **Badge a notifikácie** | červené číslo na ikone v Docku, natívne notifikácie macOS (aj z WhatsApp/Messenger) |
| **AI súhrn** | tlačidlo „Zhrň, čo mám odpovedať“ → zoznam podľa priority |
| **AI odpovede** | pre každý kanál: *Vypnuté* / *Navrhnúť (schvaľuješ ty)* / *Odpovedať automaticky* |
| **Poistky** | skupiny sa nikdy neodpisujú automaticky, whitelist/blacklist kontaktov, limit odpovedí za hodinu, oneskorenie, označenie 🤖, AI môže odpoveď „preskočiť“ (peniaze, citlivé veci, newslettery) |
| **Beh na pozadí** | zatvorenie okna aplikáciu neukončí |

## Ako to funguje

| Kanál | Čítanie | Odosielanie |
|---|---|---|
| iMessage | priamo z `~/Library/Messages/chat.db` (vyžaduje *Plný prístup na disk*) | AppleScript → Messages.app |
| WhatsApp | WhatsApp Web v zabudovanom okne (`WKWebView`) | simulované písanie do webu |
| Messenger | `facebook.com/messages` v zabudovanom okne¹ | simulované písanie do webu |
| E-mail | Apple Mail cez AppleScript (voliteľné) | Apple Mail |

¹ `messenger.com` Meta v apríli 2026 vypla; presmeruje na `facebook.com/messages`, preto je potrebný Facebook účet.

> **Dôležité:** WhatsApp ani Messenger nemajú oficiálne API pre osobné účty. Appka používa ich webové rozhranie a „číta“ ho cez JavaScript. Selektory v `Sources/MessageHub/WebScripts.swift` sa môžu po zmene webu rozbiť a bude ich treba upraviť. Rozbitie v praxi znamená, že prestanú fungovať zhrnutie a auto-odpovede pre daný kanál; samotné okno WhatsApp/Messenger a jeho notifikácie ostanú fungovať.

## Zostavenie

Potrebuješ Xcode alebo Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/s6f8ws6nmf-wq/Message-Hub.git
cd Message-Hub
./build.sh
open "build/Message Hub.app"
```

Výsledok je `build/Message Hub.app` a inštalačný **`build/MessageHub-<verzia>.dmg`** (otvor ho a presuň appku do Aplikácií). Hotové DMG nájdeš aj v GitHub Releases.

## Prvé spustenie

1. **Nastavenia → Oprávnenia:** povoľ *Plný prístup na disk* (pre iMessage), potom aplikáciu reštartuj. Pri prvom odoslaní povoľ *Automatizáciu* (Správy / Mail).
2. **WhatsApp** a **Messenger** v bočnom paneli: prihlás sa (QR kód / Facebook login). Relácia sa uloží.
3. **Nastavenia → Groq:** kľúč je predvyplnený, „Otestovať spojenie“ overí, že funguje.
4. **Nastavenia → Automatické odpovede:** uprav šablónu a pre každý kanál zvoľ režim. Odporúčam začať v režime *Navrhnúť*.
5. Základ je „čo už čaká“ pri štarte – staré správy sa **nikdy automaticky nezodpovedajú**, len nové, ktoré prídu, kým appka beží.

## Groq API kľúč

Kľúč sa zadáva v aplikácii: **Nastavenia → Groq AI → API kľúč** (uloží sa lokálne v `UserDefaults`), a potom „Otestovať spojenie“.

Chceš ho mať natvrdo v zdrojáku? Vlož ho do `Config.groqAPIKey` v `Sources/MessageHub/Config.swift`. Nikdy ho ale necommituj: GitHub push s takým kľúčom odmietne (secret scanning) a verejný kľúč Groq môže zneplatniť. Nový kľúč si vytvoríš na <https://console.groq.com/keys>.

## Súkromie

Text správ, na ktoré AI odpovedá alebo ktoré sumarizuje, sa odosiela do Groq API. Nič iné sa nikam neposiela. Všetko ostatné beží lokálne.

## Štruktúra

```
Sources/MessageHub/
  main.swift, AppDelegate.swift   okno, menu, notifikácie
  HubStore.swift                  stav, badge, fronta AI odpovedí
  GroqClient.swift                súhrn + rozhodnutie o odpovedi
  IMessageService.swift           chat.db + odoslanie
  MailService.swift               Apple Mail
  WebChannel.swift, WebScripts.swift   WhatsApp / Messenger vo WKWebView
  Views.swift                     SwiftUI rozhranie
  Settings.swift, Config.swift, Models.swift
Tools/check-js.py                 kontrola syntaxe vstreknutého JS (potrebuje node)
```

## Automatické aktualizácie

Aplikácia každých 6 hodín (a pri štarte) kontroluje **GitHub Releases** tohto repozitára. Ak nájde novšiu verziu, stiahne `MessageHub-x.y.z.zip`, nahradí sa a sama sa reštartuje (vypnúť sa dá v Nastaveniach → Aktualizácie).

Release sa vytvára automaticky pri každom pushi do `main` (verzia je v `Support/Info.plist`). Staršia možnosť – ručný tag:

```bash
git tag v1.0.1 && git push origin v1.0.1
```

Workflow `.github/workflows/release.yml` na macOS zostaví appku a vytvorí release so zipom.

## Aktualizácia na inom počítači (terminál)

Na Macu, kde je Message Hub v Aplikáciách, stačí jeden príkaz:

```bash
curl -fsSL https://raw.githubusercontent.com/s6f8ws6nmf-wq/Message-Hub/main/update.sh | bash
```

Skript použije hotový release z GitHubu (ak existuje), inak appku zostaví zo zdrojového kódu (vyžaduje `xcode-select --install`). Nastavenia a prihlásenia ostávajú zachované.

## E-mailové účty (IMAP)

Nastavenia → E-mailové účty (IMAP) → Pridať. Funguje Gmail, iCloud, Yahoo, Seznam aj vlastný server; heslá sa ukladajú do Kľúčenky. Gmail, iCloud a Yahoo vyžadujú *heslo aplikácie*. Outlook.com a väčšina firemných Microsoft účtov už neumožňuje prihlásenie heslom (len OAuth), preto tam IMAP nemusí fungovať.
