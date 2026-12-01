// swift-tools-version:5.9
import Foundation
import PackageDescription

// The service: `tokenmeter serve`, made of the Mac app's engine, usage and status code (the files in App/ that
// need no AppKit or SwiftUI) plus the pieces in Linux/ (its local server and routes). On Linux it is the
// `tokenmeter` command; on a Mac it is Tokenmeter's background service, built the same way (`swift build`).
// TOKENMETER_SERVICE leaves out the views those shared files keep for the Mac app. The Mac app itself is not
// built from this package; it is built by build-library-app.sh, which compiles every file in App/.
/// The service's sources. When a file in App/ joins the service, list it here.
let sources = [
    "App/AgentElsewhere.swift",
    "App/HostCalls.swift",
    "App/MacService.swift",
    "App/MacAppUpdate.swift",
    "App/ServiceMirror.swift",
    "App/PortCheck.swift",
    "App/AgentHistory.swift",
    "App/HistoryWork.swift",
    "App/Database.swift", "App/HistoryTables.swift", "App/HistoryMove.swift", "App/SessionShelf.swift", "App/PerformanceTally.swift", "App/Storage.swift",
    "App/AgentInstaller.swift",
    "App/AgentReporterSources.swift",
    "App/AgentReports.swift",
    "App/AgentLive.swift",
    "App/AlertRules.swift",
    "App/AlertDelivery.swift",
    "App/AlertChannels.swift",
    "App/Targets.swift",
    "App/TargetStore.swift",
    "App/Alerts.swift",
    "App/CampusGuide.swift",
    "App/CampusPainter.swift",
    "App/RoomInside.swift",
    "App/RoomInsidePainter.swift",
    "App/RoomLenses.swift",
    "App/RoomReplay.swift", "App/Stretch.swift", "App/Share.swift", "App/BatteryLog.swift", "App/ShareCompare.swift",
    "App/RoomBackfill.swift",
    "App/RoomLayout.swift",
    "App/CampusScene.swift", "App/CampusWire.swift", "App/CampusAgents.swift",
    "App/CloudPricing.swift", "App/SpendLedger.swift", "App/SpendRules.swift",
    "App/CommandLine.swift",
    "App/Doctor.swift",
    "App/Drills.swift", "App/DrillSources.swift",
    "App/DoctorNarrator.swift",
    "App/Engine.swift",
    "App/NetworkCards.swift",
    "App/HelperTraffic.swift",
    "App/NetworkTimings.swift",
    "App/EngineConfig.swift",
    "App/EngineMonitor.swift",
    "App/DigDeeper.swift",
    "App/Confidence.swift",
    "App/Evidence.swift",
    "App/StreamBeat.swift",
    "App/AgentTrace.swift",
    "App/ToolStats.swift",
    "App/Facility.swift",
    "App/Insights.swift", "App/UnnamedCallers.swift", "App/PinnedStripFigures.swift", "App/Changes.swift", "App/Forecasts.swift", "App/Visibility.swift", "App/Topology.swift",
    "App/Fleet.swift",
    "App/Mesh.swift",
    "App/MeshCrypto.swift",
    "App/MeshDNS.swift",
    "App/MeshViewers.swift",
    "App/QRCode.swift",
    "App/PhoneAlerts.swift",
    "App/GizmoBattles.swift",
    "App/GizmoGuide.swift", "App/GizmoGlossary.swift", "App/GizmoTours.swift", "App/GizmoAsk.swift",
    "App/MachineRoom.swift",
    "App/GizmoLines.swift",
    "App/GizmoMissions.swift",
    "App/GizmoPersonality.swift",
    "App/GizmoRewards.swift",
    "App/GizmoSpecialties.swift",
    "App/GizmoStore.swift",
    "App/GizmoSync.swift",
    "App/GPULoad.swift",
    "App/HTTPEngine.swift",
    "App/Kapitsa.swift",
    "App/KapitsaControl.swift",
    "App/KapitsaEngine.swift",
    "App/KapitsaRemoteEngine.swift",
    "App/LMStudioEngine.swift",
    "App/LemonadeEngine.swift",
    "App/LiteLLMEngine.swift",
    "App/Reliability.swift",
    "App/OpenAIEngine.swift",
    "App/LlamaCppEngine.swift",
    "App/MachineReader.swift",
    "App/MacSensors.swift",
    "App/MachineFacts.swift",
    "App/MachineStats.swift",
    "App/MTPLXEngine.swift",
    "App/MCPServer.swift",
    "App/Memory.swift",
    "App/NinferEngine.swift",
    "App/OMLXEngine.swift",
    "App/OllamaEngine.swift",
    "App/PhaseHistory.swift",
    "App/Footprint.swift",
    "App/Saver.swift",
    "App/SetupChecklist.swift", "App/SetupMap.swift", "App/ModelFiles.swift", "App/ModelsPage.swift", "App/Metric.swift", "App/OTLP.swift",
    "App/ServicePackage.swift",
    "App/ServiceInstallerSources.swift",
    "App/RemoteInstall.swift", "App/Updates.swift", "App/PeerTraffic.swift", "App/ToolHosts.swift", "App/ToolCalls.swift", "App/WaitBreakdown.swift", "App/WireSplit.swift",
    "App/EmptyPages.swift",
    "App/CommandPalette.swift",
    "App/SettingsIndex.swift",
    "App/AgentConnect.swift",
    "App/PowerMeter.swift",
    "App/Proxy.swift",
    "App/ProxySniffer.swift", "App/LiveTap.swift", "App/LiveWaterfall.swift", "App/MCPSniffer.swift", "App/MCPProxy.swift", "App/MCPWrap.swift", "App/MCPRewire.swift",
    "App/RequestLedger.swift",
    "App/RequestLog.swift",
    "App/RoomDrawer.swift",
    "App/RoomEvents.swift",
    "App/RoomRecorder.swift",
    "App/Requests.swift",
    "App/SessionXRay.swift", "App/TaskReceipt.swift", "App/TokenFlow.swift", "App/TokenRiver.swift", "App/EnergyTicks.swift", "App/TaskCompare.swift",
    "App/SGLangEngine.swift",
    "App/SharedHistory.swift",
    "App/SplashEngine.swift",
    "App/StrataEngine.swift",
    "App/SystemFile.swift",
    "App/LabExperiments.swift",
    "App/TensorRTEngine.swift",
    "App/TuningLab.swift", "App/LabLedger.swift", "App/LabWorkload.swift", "App/Bench.swift", "App/BenchSign.swift", "App/BenchRun.swift", "App/BenchRunner.swift", "App/BenchMesh.swift",
    "App/StatusJSON.swift",
    "App/Usage.swift",
    "App/VLLMEngine.swift",
    "Linux/CombineShim.swift",
    "Linux/Compression.swift",
    "Linux/Endpoints.swift",
    "Linux/LinuxGPU.swift",
    "Linux/LinuxIntelGPU.swift",
    "Linux/LinuxExtras.swift",
    "Linux/LinuxSystem.swift",
    "Linux/HistoryRoutes.swift",
    "Linux/LiveRoutes.swift",
    "Linux/DrillRoutes.swift",
    "Linux/MonitorRoutes.swift",
    "Linux/MeshDiscovery.swift",
    "Linux/MeshRoutes.swift",
    "Linux/AlertRoutes.swift",
    "Linux/TargetRoutes.swift",
    "Linux/SpendRoutes.swift",
    "Linux/MeshInstall.swift", "Linux/MeshUpdates.swift", "Linux/ToolRoutes.swift", "Linux/SetupRoutes.swift", "Linux/ModelRoutes.swift", "Linux/OTLPRoutes.swift",
    "Linux/ViewerRoutes.swift",
    "Linux/WebRoutes.swift",
    "Linux/WebSources.swift",
    "Linux/ServerRoutes.swift", "Linux/ShareRoutes.swift", "Linux/BenchRoutes.swift",
    "Linux/Service.swift",
    "Linux/Sockets.swift",
    "Linux/CurlFetch.swift",
    "Linux/WindowsSystem.swift", "Linux/WindowsCalls.swift",
]

/// Everything else in the folder, so SwiftPM doesn't warn about each file it doesn't use (the Mac app's views, the
/// KDE app, scripts, docs). Hidden folders such as .build and .git are skipped by SwiftPM itself.
let exclude: [String] = {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let fm = FileManager.default
    func entries(_ folder: String) -> [String] {
        let path = folder.isEmpty ? root.path : root.appendingPathComponent(folder).path
        return ((try? fm.contentsOfDirectory(atPath: path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .map { folder.isEmpty ? $0 : "\(folder)/\($0)" }
    }
    let used = Set(sources)
    return (entries("") + entries("App") + entries("Linux"))
        .filter { !used.contains($0) && !["App", "Linux", "Package.swift", "Package.resolved"].contains($0) }
        .sorted()
}()

// The history database (App/Database.swift) is SQLite. macOS ships it; on Linux and Windows its source
// (ThirdParty/CSQLite, one public-domain C file) is compiled into the service, so nothing needs installing.
#if os(macOS)
let sqliteTargets: [Target] = []
let sqliteDependencies: [Target.Dependency] = []
let sqliteLinking: [LinkerSetting] = [.linkedLibrary("sqlite3")]
#else
let sqliteTargets: [Target] = [
    .target(
        name: "CSQLite",
        path: "ThirdParty/CSQLite",
        exclude: ["README.md"],
        sources: ["sqlite3.c"],
        publicHeadersPath: "include",
        cSettings: [
            .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_OMIT_LOAD_EXTENSION"),
            .define("SQLITE_DQS", to: "0"),
            .define("SQLITE_DEFAULT_MEMSTATUS", to: "0"),
            .define("SQLITE_OMIT_DEPRECATED"),
            .define("SQLITE_OMIT_SHARED_CACHE"),
            // The size of each table, for Settings' Storage card.
            .define("SQLITE_ENABLE_DBSTAT_VTAB"),
        ]
    )
]
let sqliteDependencies: [Target.Dependency] = ["CSQLite"]
let sqliteLinking: [LinkerSetting] = []
#endif

// The local server compresses its answers with zlib (Linux/Compression.swift). macOS ships it; on Linux and
// Windows the part of its source that is needed (ThirdParty/CZlib) is compiled in, as SQLite is.
#if os(macOS)
let zlibTargets: [Target] = []
let zlibDependencies: [Target.Dependency] = []
let zlibLinking: [LinkerSetting] = [.linkedLibrary("z")]
#else
let zlibTargets: [Target] = [
    .target(
        name: "CZlib",
        path: "ThirdParty/CZlib",
        exclude: ["README.md", "LICENSE"],
        sources: ["adler32.c", "crc32.c", "deflate.c", "trees.c", "zutil.c", "inflate.c", "inftrees.c", "inffast.c"],
        publicHeadersPath: "include",
        cSettings: [.define("HAVE_UNISTD_H", .when(platforms: [.linux]))]
    )
]
let zlibDependencies: [Target.Dependency] = ["CZlib"]
let zlibLinking: [LinkerSetting] = []
#endif

let package = Package(
    name: "Tokenmeter",
    // The Mac app's own minimum (build-library-app.sh).
    platforms: [.macOS(.v14)],
    targets: sqliteTargets + zlibTargets + [
        .executableTarget(
            name: "tokenmeter",
            dependencies: sqliteDependencies + zlibDependencies,
            path: ".",
            exclude: exclude,
            sources: sources,
            swiftSettings: [.define("TOKENMETER_SERVICE")],
            linkerSettings: sqliteLinking + zlibLinking
        )
    ],
    swiftLanguageVersions: [.v5]
)
