import AppKit
import SwiftUI
import WebKit

// The Mac's Share sheet (docs/wiki/Sharing.md), the same as the KDE app's and the web dashboard's: the service makes
// the frozen, redacted card (`GET /share/card`, App/Share.swift), and the same painter the other two draw with
// (Linux/kde/ui/ShareCard.js, served by the service at /view/share.js) draws it, so a card looks the same from
// every app. A box for each field, the sizes, the span of days where a card has one, and what never goes on a
// card. Save PNG keeps the picture in Pictures/Tokenmeter with the card's figures inside it; Copy Image puts it on
// the clipboard; Share… hands the saved file to the system's share menu. Nothing is posted or uploaded from here.

/// What to make a card of: a kind (`ShareKind` raw value) and what the page it came from was showing.
struct ShareAsk: Identifiable, Equatable {
    let id = UUID()
    var kind: String
    var params: [String: String] = [:]
}

/// Opens the sheet from any page: the buttons set `asked`, the sheet at the window's root shows it.
@MainActor
final class ShareCenter: ObservableObject {
    static let shared = ShareCenter()
    @Published var asked: ShareAsk?

    func share(_ kind: String, _ params: [String: String] = [:]) { asked = ShareAsk(kind: kind, params: params) }
}

/// The small Share button a page or card puts in its header.
struct ShareButton: View {
    var kind: String
    var params: [String: String] = [:]
    var title = "Share"

    var body: some View {
        Button { ShareCenter.shared.share(kind, params) } label: {
            Label(title, systemImage: "square.and.arrow.up").font(.system(size: TextLook.pt(12))).lineLimit(1)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(RoomColors.ink.opacity(0.16)))
        .foregroundStyle(RoomColors.ink.opacity(0.85))
        .help("Make a picture of this to post. Names and addresses are left out, and you pick what else goes on it.")
        .accessibilityLabel(title)
        .fixedSize() // never squeezed: a squeezed row once drew these as tall, empty boxes
    }
}

extension View {
    /// The Share sheet, at the window's root.
    func shareSheet() -> some View { modifier(ShareSheetHost()) }
}

private struct ShareSheetHost: ViewModifier {
    @ObservedObject var center = ShareCenter.shared

    func body(content: Content) -> some View {
        content.sheet(item: $center.asked) { ask in
            ShareSheet(ask: ask) { center.asked = nil }.roomPage()
        }
    }
}

/// The parts of a card the sheet itself reads; the painter reads the rest.
private struct SheetCard: Decodable {
    struct Field: Decodable, Identifiable {
        var id: String
        var label: String
        var detail: String
        var on: Bool
    }
    var kind: String
    var title: String
    var date: String?
    var fields: [Field]
    var never: [String]
    var leaks: [String]
}

/// The size and the boxes each kind of card was last left with, kept the same way the KDE app keeps them.
private enum ShareKept {
    static let key = "shareKept"

    static var all: [String: Any] {
        guard let text = Prefs.defaults.string(forKey: key), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func boxes(_ kind: String) -> (off: [String], on: [String]) {
        let entry = (all["boxes"] as? [String: Any])?[kind] as? [String: Any]
        return (entry?["off"] as? [String] ?? [], entry?["on"] as? [String] ?? [])
    }

    static var size: String { all["size"] as? String ?? "wide" }

    static func keep(kind: String, size: String, off: [String], on: [String]) {
        var kept = all
        kept["size"] = size
        var boxes = kept["boxes"] as? [String: Any] ?? [:]
        boxes[kind] = ["off": off, "on": on]
        kept["boxes"] = boxes
        if let data = try? JSONSerialization.data(withJSONObject: kept) {
            Prefs.defaults.set(String(decoding: data, as: UTF8.self), forKey: key)
        }
    }
}

private struct ShareSheet: View {
    let ask: ShareAsk
    let close: () -> Void

    @StateObject private var painter = SharePainter()
    @State private var params: [String: String] = [:]
    @State private var off: [String] = []
    @State private var on: [String] = []
    @State private var size = "wide"
    /// The service's answer as it came, for the painter and the picture's text, and the parts the sheet reads.
    @State private var answer: Data?
    @State private var card: SheetCard?
    @State private var preview: NSImage?
    @State private var note = ""
    @State private var saved: URL?
    @State private var asked = 0
    /// "png", or for a card that moves (the Machine Room, Gizmo) "gif" or "mp4": six seconds that start over.
    @State private var format = "png"
    @State private var making = false

    private static let sizes = [("wide", "Wide 16:9"), ("square", "Square"), ("tall", "Tall 4:5")]
    private static let ranged: Set<String> = ["speed", "usage", "cloud"]
    private var leaking: Bool { !(card?.leaks.isEmpty ?? true) }
    private var moving: Bool { card?.kind == "room" || card?.kind == "gizmo" }
    private var formats: [(String, String)] {
        [("png", "Picture"), ("gif", "GIF")] + (painter.canVideo ? [("mp4", "Video")] : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Share " + (card?.title ?? "")).font(.sized(.headline))
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 18) {
                picture.frame(minWidth: 480, idealWidth: 720, maxWidth: .infinity)
                controls.frame(width: 340)
            }
        }
        .padding(18)
        .frame(minWidth: 880, idealWidth: 1120, minHeight: 520)
        .background(PainterHost(view: painter.web).frame(width: 1, height: 1).opacity(0))
        .onAppear {
            let boxes = ShareKept.boxes(ask.kind)
            params = ask.params
            off = boxes.off
            on = boxes.on
            size = ShareKept.size
            load()
        }
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(RoomColors.plate)
            if let preview {
                Image(nsImage: preview).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(6)
            } else {
                Text(card == nil && !note.isEmpty ? note : "Making the card…").font(.sized(.callout)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(24)
            }
        }
        .frame(minHeight: 300, maxHeight: 640)
    }

    // MARK: The choices

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Size", selection: Binding(get: { size }, set: { size = $0; keep(); load() })) {
                    ForEach(Self.sizes, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                if Self.ranged.contains(ask.kind) {
                    Picker("Days", selection: Binding(get: { params["range"] ?? "last30Days" }, set: { params["range"] = $0; load() })) {
                        ForEach(UsageRange.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                }
                if moving {
                    Picker("Save As", selection: Binding(get: { format }, set: { format = $0; saved = nil })) {
                        ForEach(formats, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help("A still picture, or six seconds of the card moving that start over.")
                }
                Text("ON THE CARD  ·  UNTICK WHAT YOU DON'T WANT TO SHARE")
                    .font(.system(size: TextLook.pt(10), weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                ForEach(card?.fields ?? []) { field in
                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(get: { field.on }, set: { tick(field.id, $0) })) {
                            Text(field.label).strikethrough(!field.on).foregroundStyle(field.on ? Color.primary : Color.secondary)
                        }
                        .toggleStyle(.checkbox)
                        Spacer(minLength: 6)
                        Text(field.on ? field.detail : "not shared").font(.sized(.caption)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                }
                (Text("Never on a card: ").bold() + Text((card?.never ?? []).joined(separator: ", ").lowercased() + "."))
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(RoomColors.background))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(RoomColors.line))
                if let card {
                    Text(leaking ? "Holds \(card.leaks.joined(separator: ", ")): this card can't be saved. Untick what holds it."
                                 : "✓ Checked for your machines' names and addresses: none found.")
                        .font(.sized(.caption)).foregroundStyle(leaking ? Tone.red : Tone.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !note.isEmpty && card != nil {
                    Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    Button(shownFormat == "gif" ? "Save GIF" : shownFormat == "mp4" ? "Save MP4" : "Save PNG") { Task { await save() } }
                        .keyboardShortcut(.defaultAction)
                    if shownFormat == "png" { Button("Copy Image") { Task { await copy() } } }
                    Button("Save Page") { Task { await savePage() } }
                        .help("One HTML file with the picture and its figures as text, to keep or put on a website. Nothing on it loads or runs.")
                    if let saved {
                        ShareLink(item: saved) { Label("Share…", systemImage: "square.and.arrow.up") }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                    }
                }
                .disabled(card == nil || leaking || making)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The format a save makes now: a still picture for a card that doesn't move.
    private var shownFormat: String { moving ? format : "png" }

    // MARK: Asking and drawing

    private var query: String {
        var parts = ["kind=" + escaped(ask.kind), "size=" + escaped(size)]
        for (key, value) in params.sorted(by: { $0.key < $1.key }) { parts.append(escaped(key) + "=" + escaped(value)) }
        if !off.isEmpty { parts.append("off=" + escaped(off.joined(separator: ","))) }
        if !on.isEmpty { parts.append("on=" + escaped(on.joined(separator: ","))) }
        return "/share/card?" + parts.joined(separator: "&")
    }

    private func escaped(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~,")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// Asks the service for the card as the boxes are now, then draws it; an older answer that comes late is dropped.
    private func load() {
        asked += 1
        let ticket = asked, path = query
        saved = nil
        Task {
            let got = await Task.detached { ServiceLink.request("GET", path, timeout: 8) }.value
            guard ticket == asked else { return }
            guard let got, got.code == 200, let object = try? JSONSerialization.jsonObject(with: got.body) as? [String: Any],
                  let cardObject = object["card"], let cardData = try? JSONSerialization.data(withJSONObject: cardObject),
                  let decoded = try? JSONDecoder().decode(SheetCard.self, from: cardData) else {
                answer = nil
                card = nil
                preview = nil
                note = got == nil ? "Tokenmeter's background service didn't answer, so there is no card to show."
                    : got?.code == 404 ? String(decoding: got?.body ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    : "This Tokenmeter can't make that card yet."
                return
            }
            answer = got.body
            card = decoded
            note = ""
            let image = await painter.png(answer: got.body, scale: 2)
            guard ticket == asked else { return }
            preview = image.flatMap(NSImage.init(data:))
            if image == nil { note = painter.problem ?? "The card couldn't be drawn." }
        }
    }

    private func tick(_ id: String, _ shown: Bool) {
        off.removeAll { $0 == id }
        on.removeAll { $0 == id }
        if shown { on.append(id) } else { off.append(id) }
        keep()
        load()
    }

    private func keep() { ShareKept.keep(kind: ask.kind, size: size, off: off, on: on) }

    /// The whole-size picture with the card's figures inside it, or nil (and why, in `note`).
    private func full() async -> Data? {
        guard let answer, let card, card.leaks.isEmpty else { return nil }
        guard let png = await painter.png(answer: answer, scale: 2) else {
            note = painter.problem ?? "The card couldn't be drawn."
            return nil
        }
        let object = try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
        let cardJSON = object?["card"].flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } ?? Data("{}".utf8)
        return SharePNG.embed(png, card: cardJSON)
    }

    private func fileName(_ card: SheetCard) -> String {
        let date = card.date.map { "-" + $0.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-") } ?? ""
        return "tokenmeter-\(card.kind)\(date).\(shownFormat)"
    }

    /// The loop, made by the same file the web viewer makes it with (loop.js).
    private func loop() async -> Data? {
        guard let answer, let card, card.leaks.isEmpty else { return nil }
        making = true
        note = shownFormat == "gif" ? "Making the GIF…" : "Making the video…"
        defer { making = false }
        guard let data = await painter.loop(answer: answer, format: shownFormat) else {
            note = painter.problem ?? "The loop couldn't be made."
            return nil
        }
        note = ""
        return data
    }

    private func save() async {
        let made: Data?
        if shownFormat == "png" { made = await full() } else { made = await loop() }
        guard let card, let png = made else { return }
        write(png, card: card, ext: shownFormat)
    }

    /// The card as one HTML page: the picture, its figures as text, and the card in its head (`Share.page`).
    private func savePage() async {
        guard let answer, let card, card.leaks.isEmpty else { return }
        guard let html = await painter.page(answer: answer, scale: 2) else {
            note = painter.problem ?? "The page couldn't be made."
            return
        }
        write(Data(html.utf8), card: card, ext: "html")
    }

    /// Writes a made file in Pictures/Tokenmeter, numbered when the name is taken.
    private func write(_ data: Data, card: SheetCard, ext: String) {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        let folder = pictures.appendingPathComponent("Tokenmeter", isDirectory: true)
        let base = fileName(card).replacingOccurrences(of: ".\(shownFormat)", with: "")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var url = folder.appendingPathComponent(base + "." + ext)
            var number = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = folder.appendingPathComponent("\(base)-\(number).\(ext)")
                number += 1
            }
            try data.write(to: url)
            saved = url
            note = "Saved as \(url.path)"
        } catch {
            note = "It couldn't be saved: \(error.localizedDescription)"
        }
    }

    private func copy() async {
        guard let png = await full() else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(png, forType: .png)
        if let image = NSImage(data: png), let tiff = image.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        note = "Copied. Paste it into a post."
    }
}

/// Draws cards with the service's own painter in a page that is never shown: share.js with the campus and
/// Gizmo painters it draws with, fetched once from the service, so the picture matches the other apps'.
@MainActor
private final class SharePainter: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    private(set) var problem: String?
    /// Whether this Mac's web engine can make H.264 video, known once the painter has loaded.
    @Published private(set) var canVideo = false
    private var ready: Task<Bool, Never>?
    private var loaded: CheckedContinuation<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }

    /// The card drawn at `scale` times its logical size, as PNG, or nil (and why, in `problem`).
    func png(answer: Data, scale: Double) async -> Data? {
        guard await start() else { return nil }
        // The answer is JSON, which JavaScript reads as it is.
        let text = String(decoding: answer, as: UTF8.self)
        do {
            let result = try await web.evaluateJavaScript("tokenmeterPaint(\(text), \(scale))")
            guard let url = result as? String, let comma = url.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(url[url.index(after: comma)...])) else {
                problem = "The card couldn't be drawn."
                return nil
            }
            return data
        } catch {
            problem = "The card couldn't be drawn: \(error.localizedDescription)"
            return nil
        }
    }

    /// The card as one HTML page (`Share.page` in share.js), or nil (and why, in `problem`).
    func page(answer: Data, scale: Double) async -> String? {
        guard await start() else { return nil }
        let text = String(decoding: answer, as: UTF8.self)
        do {
            guard let html = try await web.evaluateJavaScript("tokenmeterPage(\(text), \(scale))") as? String, !html.isEmpty else {
                problem = "The page couldn't be made. Update Tokenmeter's background service and try again."
                return nil
            }
            return html
        } catch {
            problem = "The page couldn't be made: \(error.localizedDescription)"
            return nil
        }
    }

    /// The card's six-second loop as a GIF or an MP4, or nil (and why, in `problem`). The page makes it while this
    /// waits, a look every tenth of a second.
    func loop(answer: Data, format: String) async -> Data? {
        guard await start() else { return nil }
        let text = String(decoding: answer, as: UTF8.self)
        do {
            _ = try await web.evaluateJavaScript("tokenmeterLoop(\(text), \"\(format == "mp4" ? "mp4" : "gif")\")")
            for _ in 0..<1200 {
                try await Task.sleep(nanoseconds: 100_000_000)
                guard let made = try await web.evaluateJavaScript("JSON.stringify(tokenmeterMade)") as? String,
                      let object = try? JSONSerialization.jsonObject(with: Data(made.utf8)) as? [String: Any] else { continue }
                if let base64 = object["data"] as? String, let data = Data(base64Encoded: base64) { return data }
                problem = object["problem"] as? String ?? "The loop couldn't be made."
                return nil
            }
            problem = "The loop took too long to make."
        } catch {
            problem = "The loop couldn't be made: \(error.localizedDescription)"
        }
        return nil
    }

    /// Loads the empty page and the painters into it, once.
    private func start() async -> Bool {
        if let ready { return await ready.value }
        let task = Task { @MainActor () -> Bool in
            let sources = await Task.detached { () -> [String]? in
                var got: [String] = []
                for path in ["/view/campus.js", "/view/figure.js", "/view/share.js", "/view/loop.js"] {
                    guard let answer = ServiceLink.request("GET", path, timeout: 5), answer.code == 200 else { return nil }
                    got.append(String(decoding: answer.body, as: UTF8.self))
                }
                return got
            }.value
            guard let sources else {
                problem = "Tokenmeter's background service didn't send its card painter. Update it and try again."
                return false
            }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                loaded = done
                // A localhost address, which browsers count as secure, so the video encoder is there.
                web.loadHTMLString("<!doctype html><html><body style=\"margin:0\"><canvas id=\"card\"></canvas></body></html>",
                                   baseURL: URL(string: "http://localhost/"))
            }
            do {
                // Each ends in a value, since WebKit's async call can't hand back undefined.
                for source in sources { _ = try await web.evaluateJavaScript(source + "\n;true") }
                _ = try await web.evaluateJavaScript(Self.entry)
                canVideo = (try? await web.evaluateJavaScript("Loop.canVideo()")) as? Bool ?? false
                return true
            } catch {
                problem = "The card painter didn't load: \(error.localizedDescription)"
                return false
            }
        }
        ready = task
        let ok = await task.value
        if !ok { ready = nil }
        return ok
    }

    /// Paints the service's answer onto the page's canvas and hands back a PNG data URL.
    private static let entry = """
    var tokenmeterPaint = function (answer, scale) {
        // Cut to what it shows, as on the other apps: no empty band where boxes were left unticked.
        if (Share.shrink) Share.shrink(answer);
        var size = Share.logical(answer.card);
        var canvas = document.getElementById("card");
        canvas.width = Math.round(size.width * scale);
        canvas.height = Math.round(size.height * scale);
        Share.paint(canvas.getContext("2d"), answer, scale, 0);
        return canvas.toDataURL("image/png");
    };
    var tokenmeterPage = function (answer, scale) {
        return Share.page(answer.card, tokenmeterPaint(answer, scale));
    };
    var tokenmeterMade = null;
    var tokenmeterLoop = function (answer, format) {
        tokenmeterMade = null;
        var base64 = function (bytes) {
            var text = "";
            for (var i = 0; i < bytes.length; i += 32768) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
            return btoa(text);
        };
        setTimeout(function () {
            try {
                if (format === "gif") { tokenmeterMade = { data: base64(Loop.gifOf(Share, answer)) }; return; }
                var made = Loop.videoOf(Share, answer);
                if (!made) { tokenmeterMade = { problem: "This Mac can't make the video. Save a GIF instead." }; return; }
                made.then(function (bytes) {
                    tokenmeterMade = bytes ? { data: base64(bytes) } : { problem: "This Mac can't make the video. Save a GIF instead." };
                }, function (error) { tokenmeterMade = { problem: "The video couldn't be made: " + error }; });
            } catch (error) { tokenmeterMade = { problem: "The loop couldn't be made: " + error }; }
        }, 0);
        return true;
    };
    true;
    """

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume()
        loaded = nil
    }
}

/// Keeps the painter's page in the window, out of sight, so WebKit draws it as it would a shown page.
private struct PainterHost: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
