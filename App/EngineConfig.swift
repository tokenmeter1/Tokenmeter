import Foundation
#if canImport(SwiftUI) && !TOKENMETER_SERVICE
import AppKit
import SwiftUI
#endif

/// The kinds of inference engine the user can add. Add a case when another engine gets an `InferenceEngine`.
enum EngineKind: String, Codable, CaseIterable, Identifiable {
    case kapitsa
    case omlx
    case mtplx
    case splash
    case vllm
    case llamacpp
    case lmstudio
    case ollama
    case lemonade
    case ninfer
    case strata
    case basalt
    case adamant
    case sglang
    case tensorrt = "trtllm"
    case litellm
    /// Any other server that speaks the OpenAI API (`OpenAIEngine`).
    case openai

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .kapitsa: return "Kapitsa"
        case .omlx: return "oMLX"
        case .mtplx: return "MTPLX"
        case .splash: return "Splash"
        case .vllm: return "vLLM"
        case .llamacpp: return "llama.cpp"
        case .lmstudio: return "LM Studio"
        case .ollama: return "Ollama"
        case .lemonade: return "Lemonade"
        case .ninfer: return "NInfer"
        case .strata: return "Strata"
        case .basalt: return "Basalt"
        case .adamant: return "Adamant"
        case .sglang: return "SGLang"
        case .tensorrt: return "TensorRT-LLM"
        case .litellm: return "LiteLLM"
        case .openai: return "Other (OpenAI-compatible)"
        }
    }
    /// The port the engine serves on unless told otherwise.
    var defaultPort: Int {
        switch self {
        case .kapitsa, .llamacpp, .ninfer, .basalt, .adamant, .openai: return 8080
        case .strata: return 8095
        case .omlx, .mtplx, .splash, .vllm, .tensorrt: return 8000
        case .sglang: return 30000
        case .lmstudio: return 1234
        case .ollama: return 11434
        case .lemonade: return 13305
        case .litellm: return 4000
        }
    }
    /// Whether the server may need an API key: oMLX for its admin API, Kapitsa to ask an older server its model,
    /// the others when they were started with one.
    var usesAPIKey: Bool { true }
    /// Whether the engine runs only on Apple silicon Macs. On Linux it is added by the Mac's address and read over
    /// the network; what it finds through files and processes on its own machine isn't there.
    var appleSiliconOnly: Bool { [.kapitsa, .omlx, .mtplx, .splash].contains(self) }
    /// Whether the engine keeps its state in a data folder on this Mac (Kapitsa's KAPITSA_HOME).
    var usesDataFolder: Bool { self == .kapitsa }
    /// What the Add/Edit Engine sheet says under the fields about where the figures come from.
    var note: String? {
        switch self {
        case .kapitsa:
            #if os(macOS)
            return nil
            #else
            return "Over the network Kapitsa says only which model it serves. For live speed, requests and totals, also run Tokenmeter on that Mac (it answers other machines on port 7733 unless it is kept to itself)."
            #endif
        case .omlx:
            return "Live speed comes from oMLX's admin API, which needs the server's main API key. Without it the card shows totals, requests and memory."
        case .mtplx:
            return "Figures come from MTPLX's dashboard snapshot (/v1/mtplx/snapshot). Add the API key if the server was started with --api-key."
        case .splash:
            return "Figures come from Splash's /status. Add the API key if the server has one (SPLASH_API_KEY, or the Splash app's key)."
        case .vllm:
            return "Works with vLLM (its Prometheus /metrics) and vllm-mlx (its /v1/status). Add the API key if the server was started with --api-key."
        case .llamacpp:
            return "Start llama-server with --metrics for speed and token totals; without it the card shows the model, slots and requests from /props and /slots."
        case .lmstudio:
            return "Figures come from LM Studio's /api/v1/models: the loaded model, its context and parallel slots. LM Studio reports no live speed. Add the API token if \"Require authentication\" is on."
        case .ollama:
            return "Figures come from Ollama's /api/ps: the models in memory, their size, context and how much is on the GPU. Ollama reports no live speed or token counts. It needs no key unless a proxy in front of it asks for one."
        case .lemonade:
            return "Figures come from Lemonade's /api/v1/health, /stats and /system-stats: the loaded model, live speed, totals and the GPU's memory. Lemonade before its 2026 releases listened on 8000 and reports no totals. Add the key if LEMONADE_API_KEY is set."
        case .ninfer:
            #if os(macOS)
            return "NInfer runs on Linux with an NVIDIA GPU: add it by that machine's address (start ninfer-serve with --host 0.0.0.0). Figures come from its /metrics and /monitor/info. Add the API key if it was started with --api-key."
            #else
            return "Figures come from ninfer-serve's /metrics and /monitor/info. Add the API key if it was started with --api-key (or server.api_key in its config)."
            #endif
        case .strata:
            return "Figures come from Strata's /health and /metrics: live speed, slots, totals, recent requests, experts in VRAM and the GPU. `strata serve` uses port 8095, the Strata app 8080. Add the API key if it has one (--api-key, STRATA_API_KEY or \"api_key\" in its config)."
        case .basalt:
            #if os(macOS)
            return "Basalt runs on Linux or Windows with an NVIDIA Blackwell GPU: add it by that machine's address (start it with --host 0.0.0.0). Figures come from its /health and /metrics. Add the API key if it was started with --api-key."
            #else
            return "Figures come from Basalt's /health and /metrics: live speed, slots, totals, recent requests, experts in VRAM and on disk, model swaps and the GPUs. Add the API key if it was started with --api-key."
            #endif
        case .adamant:
            #if os(macOS)
            return "Adamant runs on Linux or Windows with an NVIDIA RTX 40 or 30-series (Ada or Ampere) GPU: add it by that machine's address (start it with --host 0.0.0.0). Figures come from its /health and /metrics, as for Basalt. Add the API key if it was started with --api-key."
            #else
            return "Figures come from Adamant's /health and /metrics, as for Basalt: live speed, slots, totals, recent requests, experts in VRAM, on a peer GPU and on disk, model swaps and the GPUs. Add the API key if it was started with --api-key."
            #endif
        case .sglang:
            #if os(macOS)
            return "SGLang runs on Linux with an NVIDIA GPU (a DGX Spark, say): add it by that machine's address (start it with --host 0.0.0.0, port 30000 unless --port says otherwise). Start it with --enable-metrics for token totals and Usage. Add the API key if it was started with --api-key."
            #else
            return "Figures come from SGLang's /model_info and /metrics, which needs --enable-metrics; without it newer releases still give live speed and requests from /v1/loads. Add the API key if it was started with --api-key."
            #endif
        case .tensorrt:
            #if os(macOS)
            return "TensorRT-LLM runs on Linux with an NVIDIA GPU (a DGX Spark, say): add trtllm-serve by that machine's address (start it with --host 0.0.0.0; NVIDIA's Spark guides use port 8355). For figures, put enable_iter_perf_stats: true and return_perf_metrics: true in its --extra_llm_api_options file."
            #else
            return "Figures come from trtllm-serve's /v1/models and /prometheus/metrics. Put enable_iter_perf_stats: true and return_perf_metrics: true in its --extra_llm_api_options file for live speed, token totals and Usage. NVIDIA's DGX Spark guides use port 8355."
            #endif
        case .litellm:
            return "A card for each model the proxy routes to, from its /v1/model/info. For live speed, requests, tokens, spend and time to first token, add prometheus to callbacks under litellm_settings in its config (no Enterprise licence needed). With a database it also lists each request (/spend/logs). Add the master key (LITELLM_MASTER_KEY). Models it sends to a server Tokenmeter already watches are counted in Usage on that server's card only."
        case .openai:
            return "For a server that isn't on this list but speaks the OpenAI API: mlx-lm, TabbyAPI, KoboldCpp, llama-swap, Jan, text-generation-webui, LocalAI, TGI and the like. Tokenmeter reads its model list (/v1/models) and, where it has one, a Prometheus /metrics page with TGI's, vLLM's or llama.cpp's series; KoboldCpp and TabbyAPI say a little more. What the server doesn't report (often live speed, tokens and timings) is counted when your apps go through Tokenmeter's Engine Proxy. Add the API key if it asks for one."
        }
    }
}

/// One inference engine the user added in the sidebar's Machines section.
struct EngineConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: EngineKind
    var name: String
    var server: String
    var port: Int
    /// The key the server expects, for engines that need one; nil when none is set.
    var apiKey: String?
    /// Kapitsa's data folder (KAPITSA_HOME) when it isn't the default; nil for the default or other engines.
    var dataFolder: String?

    var address: String { "\(server):\(port)" }
    /// The key this server's use is recorded under in `UsageStore`.
    var usageKey: String { UsageStore.serverKey(host: server, port: port) }
}

/// The user's saved engines, kept in UserDefaults as JSON.
@MainActor
final class EngineConfigStore: ObservableObject, MirroredStore {
    static let shared = EngineConfigStore()
    nonisolated static let key = "engineConfigs"

    @Published private(set) var engines: [EngineConfig] = []
    #if canImport(SwiftUI) && !TOKENMETER_SERVICE
    /// The Add/Edit Engine sheet being shown, and the engine awaiting delete confirmation.
    @Published var editing: EngineEditor.Draft?
    @Published var deleting: EngineConfig?
    #endif

    private init() {
        if let data = Prefs.defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([EngineConfig].self, from: data) {
            engines = saved
        }
    }

    /// Adds the engine, or replaces the saved one with the same id.
    func save(_ engine: EngineConfig) {
        if ServiceLink.isClient {
            var fields: [String: Any] = ["kind": engine.kind.rawValue, "name": engine.name, "server": engine.server, "port": engine.port,
                                         "apiKey": engine.apiKey ?? ""]
            if engines.contains(where: { $0.id == engine.id }) { fields["id"] = engine.id.uuidString }
            if let folder = engine.dataFolder { fields["dataFolder"] = folder }
            if let problem = ServiceMirror.change("POST", "/engines", json: fields, refresh: ["engines"]) {
                FileHandle.standardError.write(Data("Background service: the engine wasn't saved: \(problem)\n".utf8))
            }
            return
        }
        if let index = engines.firstIndex(where: { $0.id == engine.id }) {
            engines[index] = engine
        } else {
            engines.append(engine)
        }
        persist()
    }

    func delete(_ engine: EngineConfig) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/engines?id=\(engine.id.uuidString)", refresh: ["engines"])
            #if canImport(SwiftUI) && !TOKENMETER_SERVICE
            if AppStore.shared.engine == engine.id { AppStore.shared.engine = nil }
            #endif
            return
        }
        engines.removeAll { $0.id == engine.id }
        #if canImport(SwiftUI) && !TOKENMETER_SERVICE
        if AppStore.shared.engine == engine.id { AppStore.shared.engine = nil }
        #endif
        persist()
    }

    // MARK: Shown from the background service

    struct Mirror: Codable { var engines: [EngineConfig] }

    func mirror(since: Double?) -> Mirror { Mirror(engines: engines) }

    func adopt(_ mirror: Mirror) -> Double? {
        if engines != mirror.engines { engines = mirror.engines }
        return nil
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(engines) { Prefs.defaults.set(data, forKey: Self.key) }
        #if os(Linux) || os(Windows)
        // The Linux service can be stopped at any moment, and its Foundation writes settings out only when asked.
        Prefs.defaults.synchronize()
        #endif
    }
}

#if canImport(SwiftUI) && !TOKENMETER_SERVICE
// MARK: - Sidebar

/// The sidebar's Machines section: this Mac first, then every machine added under Other Machines, each with a dot
/// that says whether it answers. A machine opens to show the engines saved on it: this Mac's own, which can be
/// edited and deleted here, and for another machine the ones its Tokenmeter lists, which are only to look at.
/// This Mac starts open and the others shut, so a mesh of many machines stays a short list; which were opened or
/// shut since is kept. The section itself folds at its heading, like every section of the sidebar.
struct MachinesSection: View {
    @ObservedObject var store = EngineConfigStore.shared
    @ObservedObject var fleet = FleetStore.shared
    /// The machines that are not as they start out ("here" or the address a machine was added by), one per line.
    @AppStorage("sidebarMachinesFlipped", store: Prefs.defaults) private var flipped = ""

    private func isOpen(_ machine: String) -> Binding<Bool> {
        let usual = machine == "here"
        return Binding(get: { flipped.components(separatedBy: "\n").contains(machine) != usual },
                       set: { open in
                           var names = flipped.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != machine }
                           if open != usual { names.append(machine) }
                           flipped = names.joined(separator: "\n")
                       })
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: isOpen("here")) {
                if store.engines.isEmpty {
                    Text("No engines yet").font(.sized(.callout)).foregroundStyle(.secondary)
                }
                ForEach(store.engines) { engine in
                    // The tag must stay the outermost modifier, or the row can't be selected (see MainWindow.row).
                    EngineRow(engine: engine,
                              onEdit: { store.editing = .init(original: engine) },
                              onDelete: { store.deleting = engine })
                        .tag(SidebarItem.engine(engine.id))
                }
            } label: {
                MachineRow(title: "This Mac", online: true, engines: store.engines.count, help: StatusReport.machineName)
                    .tag(SidebarItem.server("here"))
            }
            ForEach(fleet.peers) { peer in
                let engines = fleet.sharedEngines.filter { $0.machine == peer.address }
                let row = MachineRow(title: peer.report?.host ?? peer.address, online: peer.isOnline, engines: engines.count,
                                     help: peer.address + (peer.isOnline ? "" : " · not answering"))
                if engines.isEmpty {
                    row.tag(SidebarItem.server(peer.address))
                } else {
                    // The engines saved on that machine: listed, never edited or deleted here.
                    DisclosureGroup(isExpanded: isOpen(peer.address)) {
                        ForEach(engines) { shared in
                            RemoteEngineRow(shared: shared)
                                .tag(SidebarItem.remoteEngine(machine: shared.machine, id: shared.engine.id))
                        }
                    } label: {
                        row.tag(SidebarItem.server(peer.address))
                    }
                }
            }
        } header: {
            HStack {
                Text("Machines")
                Spacer()
                Button { store.editing = .init(original: nil) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add Engine")
                    .accessibilityLabel("Add Engine")
            }
        }
    }
}

/// A machine's row in the sidebar: its name, and a dot that says whether it answers.
private struct MachineRow: View {
    let title: String
    let online: Bool
    let engines: Int
    let help: String

    var body: some View {
        HStack(spacing: 2) {
            Label(title, systemImage: "server.rack").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Circle().fill(online ? Tone.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), machine, \(online ? "online" : "not answering"), \(engines == 1 ? "1 engine" : "\(engines) engines")")
    }
}

/// Presents the Add/Edit Engine sheet and the delete confirmation. Attach it outside the sidebar `List`:
/// modifiers on a list `Section` are applied to each of its rows, which presented the sheet more than once.
private struct EngineSheets: ViewModifier {
    @ObservedObject var store = EngineConfigStore.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $store.editing) { draft in
                EngineEditor(original: draft.original) { store.save($0) }.roomPage()
            }
            .alert("Are you sure you want to delete “\(store.deleting?.name ?? "")”?",
                   isPresented: Binding(get: { store.deleting != nil }, set: { if !$0 { store.deleting = nil } }),
                   presenting: store.deleting) { engine in
                Button("Delete", role: .destructive) { store.delete(engine) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It will be removed from Tokenmeter. The server itself is not affected.")
            }
    }
}

extension View {
    func engineSheets() -> some View { modifier(EngineSheets()) }
}

private struct EngineRow: View {
    let engine: EngineConfig
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            Label(engine.name, systemImage: "cpu").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if hovering {
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .help("Edit")
                    .accessibilityLabel("Edit \(engine.name)")
                Button(action: onDelete) { Image(systemName: "trash") }
                    .help("Delete")
                    .accessibilityLabel("Delete \(engine.name)")
            }
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(engine.kind.displayName) · \(engine.address)")
        .contextMenu {
            Button("Edit…", action: onEdit)
            Button("Delete…", role: .destructive, action: onDelete)
        }
        .accessibilityAction(named: "Edit", onEdit)
        .accessibilityAction(named: "Delete", onDelete)
    }
}

/// An engine saved on another machine's Tokenmeter: its name with a mark saying whose it is. It has no edit or
/// delete, here or in a menu, because it isn't this Mac's to change.
private struct RemoteEngineRow: View {
    let shared: FleetStore.SharedEngine

    var body: some View {
        HStack(spacing: 2) {
            Label(shared.engine.name, systemImage: "cpu").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "network").font(.sized(.caption)).foregroundStyle(.secondary)
                .accessibilityLabel("From \(shared.machineName)’s Tokenmeter")
        }
        .contentShape(Rectangle())
        .help("\(shared.engine.kindName) · \(shared.address) · from \(shared.machineName)’s Tokenmeter. Edit or remove it on that machine.")
    }
}

// MARK: - Add / Edit sheet

struct EngineEditor: View {
    /// What the sheet opens on: a saved engine to edit, or nil to add one.
    struct Draft: Identifiable {
        let id = UUID()
        let original: EngineConfig?
    }

    let original: EngineConfig?
    let onSave: (EngineConfig) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: EngineKind
    @State private var name: String
    @State private var server: String
    @State private var port: String
    @State private var apiKey: String
    @State private var dataFolder: String

    init(original: EngineConfig?, onSave: @escaping (EngineConfig) -> Void) {
        self.original = original
        self.onSave = onSave
        _kind = State(initialValue: original?.kind ?? .kapitsa)
        _name = State(initialValue: original?.name ?? "")
        _server = State(initialValue: original?.server ?? "")
        _port = State(initialValue: original.map { String($0.port) } ?? "")
        _apiKey = State(initialValue: original?.apiKey ?? "")
        _dataFolder = State(initialValue: original?.dataFolder ?? "")
    }

    private var portNumber: Int? {
        guard let value = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(value) else { return nil }
        return value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !server.trimmingCharacters(in: .whitespaces).isEmpty
            && portNumber != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(original == nil ? "Add Engine" : "Edit Engine").font(.sized(.headline))
                Text(original == nil ? "Connect Tokenmeter to an inference engine server."
                                     : "Change how Tokenmeter reaches this engine.")
                    .font(.sized(.callout)).foregroundStyle(.secondary)
            }
            Form {
                Picker("Engine", selection: $kind) {
                    ForEach(EngineKind.allCases) { Text($0.displayName).tag($0) }
                }
                TextField("Name", text: $name, prompt: Text("e.g. Studio Mac"))
                TextField("Server", text: $server, prompt: Text("127.0.0.1 or hostname"))
                TextField("Port", text: $port, prompt: Text(String(kind.defaultPort)))
                if kind.usesAPIKey {
                    SecureField("API Key", text: $apiKey, prompt: Text("Optional"))
                }
                if kind.usesDataFolder {
                    LabeledContent("Data Folder") {
                        HStack {
                            Text(dataFolder.isEmpty ? "~/.cache/kapitsa (default)" : dataFolder)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button("Choose…") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = true
                                panel.canChooseFiles = false
                                if panel.runModal() == .OK, let url = panel.url { dataFolder = url.path }
                            }
                            if !dataFolder.isEmpty { Button("Reset") { dataFolder = "" } }
                        }
                    }
                }
            }
            .formStyle(.columns)
            if kind == .kapitsa {
                Text("Kapitsa servers on this Mac are found through the run/ and logs/ folders in the data folder; change it only if you set KAPITSA_HOME. The API key is used only to ask an older Kapitsa (no control socket) which model it serves.")
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let note = kind.note {
                Text(note)
                    .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let portNumber else { return }
                    var engine = original ?? EngineConfig(kind: kind, name: "", server: "", port: portNumber)
                    engine.kind = kind
                    engine.name = name.trimmingCharacters(in: .whitespaces)
                    engine.server = server.trimmingCharacters(in: .whitespaces)
                    engine.port = portNumber
                    let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    engine.apiKey = kind.usesAPIKey && !key.isEmpty ? key : nil
                    engine.dataFolder = kind.usesDataFolder && !dataFolder.isEmpty ? dataFolder : nil
                    onSave(engine)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
#endif
