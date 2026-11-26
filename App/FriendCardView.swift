#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// The Tuning Lab's Compare With a Card: a friend's Tokenmeter PNG or page, picked or dropped, set beside your own
/// card of the same kind by the service (`POST /share/compare`), and the cards you kept (`GET /share/friends`).
/// Only the start of the file is sent: the card sits there. A card is a file anyone can edit, so it is never verified.
struct FriendCardView: View {
    @State private var answer: FriendAnswer?
    /// The file's start, in base64, to keep it once it's been read.
    @State private var data = ""
    @State private var problem = ""
    @State private var picking = false
    @State private var kept: [FriendAnswer.Kept] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Compare With a Card").font(.sized(.headline))
                Spacer()
                Button("Compare With a Card…") { picking = true }
            }
            if answer == nil {
                Text("Drop a friend's Tokenmeter PNG or page here, or pick one. Tokenmeter reads only the figures inside it and sets them beside yours; a Standard Run v1 card beside your own Standard Run compares like for like.")
                    .font(.sized(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !problem.isEmpty { Text(problem).font(.sized(.callout)).foregroundStyle(Tone.red) }
            if let answer { comparison(answer) }
            if !kept.isEmpty { keptList }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { read(url) }
            }
            return true
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.png, .html]) { result in
            if case .success(let url) = result { read(url) }
        }
        .task { loadKept() }
    }

    // MARK: Reading and asking

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { problem = "That file couldn't be opened."; return }
        let head = (try? handle.read(upToCount: ShareReader.head)) ?? Data()
        try? handle.close()
        send(head.base64EncodedString(), keep: false)
    }

    private func send(_ base64: String, keep: Bool) {
        problem = ""
        Task {
            let got = await Task.detached {
                ServiceLink.request("POST", "/share/compare", json: ["data": base64, "keep": keep], timeout: 10)
            }.value
            guard let got else { problem = "Tokenmeter's background service didn't answer."; return }
            guard got.code == 200, let decoded = try? JSONDecoder().decode(FriendAnswer.self, from: got.body) else {
                problem = String(decoding: got.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return
            }
            answer = decoded
            data = base64
            if keep { loadKept() }
        }
    }

    private func loadKept() {
        Task {
            let got = await Task.detached { ServiceLink.request("GET", "/share/friends", timeout: 5) }.value
            kept = got.flatMap { try? JSONDecoder().decode(FriendAnswer.KeptList.self, from: $0.body) }?.cards ?? []
        }
    }

    private func open(_ id: String) {
        Task {
            let path = "/share/friends?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)
            let got = await Task.detached { ServiceLink.request("GET", path, timeout: 5) }.value
            if let got, got.code == 200, let decoded = try? JSONDecoder().decode(FriendAnswer.self, from: got.body) {
                answer = decoded
                data = ""
            }
        }
    }

    private func remove(_ id: String) {
        Task {
            let path = "/share/friends?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)
            _ = await Task.detached { ServiceLink.request("DELETE", path, timeout: 5) }.value
            if answer?.kept == id { answer = nil }
            loadKept()
        }
    }

    // MARK: Showing

    private func tint(_ tone: String) -> Color {
        tone == "better" ? Tone.green : tone == "worse" ? Tone.amber : .secondary
    }

    private func comparison(_ answer: FriendAnswer) -> some View {
        let result = answer.comparison
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(result.title).font(.sized(.callout).weight(.semibold)).lineLimit(1)
                Spacer()
                Text(result.verdict).font(.sized(.caption)).foregroundStyle(result.comparable ? Tone.green : Tone.amber).lineLimit(1)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Test")
                    Text(result.mine).lineLimit(1)
                    Text(result.theirs).lineLimit(1)
                    Text("Difference").gridColumnAlignment(.trailing)
                }
                .font(.sized(.caption)).foregroundStyle(.secondary)
                ForEach(result.rows, id: \.id) { row in
                    GridRow {
                        Text(row.label)
                        Text(row.mine).monospacedDigit()
                        Text(row.theirs).monospacedDigit()
                        Text(row.difference).foregroundStyle(tint(row.tone))
                    }
                    .font(.sized(.callout))
                }
            }
            ForEach(result.notes, id: \.self) { note in
                Text(note).font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            (Text("Not verified: ").bold().foregroundColor(Tone.amber)
             + Text("a card is a file anyone can edit, so treat its figures as what someone says. Nothing from it is kept unless you press Keep Beside My Runs."))
                .font(.sized(.caption)).fixedSize(horizontal: false, vertical: true)
            HStack {
                if answer.kept == nil, !data.isEmpty {
                    Button("Keep Beside My Runs") { send(data, keep: true) }.buttonStyle(.borderedProminent)
                }
                Button("Close") { self.answer = nil; data = "" }
            }
        }
    }

    private var keptList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Kept beside your runs").font(.sized(.caption)).foregroundStyle(.secondary)
            ForEach(kept) { card in
                HStack(spacing: 10) {
                    Text(card.line).lineLimit(1)
                    Spacer()
                    Text(card.date ?? "").font(.sized(.caption)).foregroundStyle(.secondary)
                    Button("Compare") { open(card.id) }
                    Button { remove(card.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Stop keeping this card")
                }
                .font(.sized(.callout))
            }
        }
    }
}

/// What `POST /share/compare` and `GET /share/friends?id=` answer, and the kept list.
struct FriendAnswer: Decodable {
    var comparison: ShareComparison
    var kept: String?

    struct Kept: Decodable, Identifiable {
        var id: String
        var title: String
        var subject: String
        var chips: [String]
        var date: String?
        var line: String { ([title, subject] + chips).filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    struct KeptList: Decodable { var cards: [Kept] }
}
#endif
