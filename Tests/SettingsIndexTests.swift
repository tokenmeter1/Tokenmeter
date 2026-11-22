import Foundation

/// U5: Settings in six sections, the same on both windows, with a search that finds any setting.
extension Tests {
    static func settingsIndex() {
        equal(SettingsIndex.Section.allCases.map(\.title), ["General", "Alerts", "Machines and Sharing", "Proxy", "Gizmo", "About"],
              "six sections, in the rail's and the buttons' order")
        for platform in [CommandPalette.Platform.mac, .linux] {
            let parts = SettingsIndex.entries(platform).map(\.part)
            equal(Set(parts).count, parts.count, "each setting is listed once")
            expect(!parts.contains("agents"), "coding agents are a page of their own, not a setting")
            for section in SettingsIndex.Section.allCases {
                expect(SettingsIndex.entries(platform).contains { $0.section == section }, "\(section.title) holds a setting")
            }
        }
        equal(SettingsIndex.section(of: "status", .linux), .machines, "the status endpoint is under Machines and Sharing")
        equal(SettingsIndex.section(of: "monitor", .mac), .general, "Show Getting Set Up is under General")
        equal(SettingsIndex.section(of: "menubar", .linux), nil, "the menu bar speed is the Mac's only")

        equal(SettingsIndex.search("share", platform: .linux).first?.part, "status", "a word it is about finds a setting")
        equal(SettingsIndex.search("humor", platform: .mac).first?.part, "humor", "Gizmo's humor by its name")
        equal(SettingsIndex.search("proxy", platform: .linux).first?.part, "proxy", "the title first")
        expect(SettingsIndex.search("", platform: .linux).isEmpty, "nothing typed finds nothing")
        expect(SettingsIndex.search("zzqx", platform: .linux).isEmpty, "a word that matches nothing finds nothing")
        let gizmo = SettingsIndex.search("gizmo", platform: .linux).map(\.part)
        expect(["gizmo", "humor", "gizmoNotify", "gizmoReset"].allSatisfy(gizmo.contains), "a section's name finds all its settings")

        // The palette finds the same settings, and "Agents" is a page.
        let items = CommandPalette.items(CommandPalette.Sources(platform: .linux))
        for entry in SettingsIndex.entries(.linux) {
            expect(items.contains { $0.action == "settings:\(entry.part)" }, "the palette finds \(entry.title)")
        }
        expect(items.contains { $0.action == "page:agents" }, "the palette opens the Agents page")
        equal(CommandPalette.search("agents", in: items).first(where: { $0.group == .pages })?.action, "page:agents",
              "typing agents finds the Agents page first")

        // Every setting the Getting set up card or the palette opens is one Settings can scroll to.
        for step in SetupChecklist.steps(.init(platform: .linux, startsAtLogin: false)) where step.action.hasPrefix("settings:") {
            expect(SettingsIndex.section(of: String(step.action.dropFirst("settings:".count)), .linux) != nil, "\(step.action) is in Settings")
        }

        // Both windows show what the index lists: KDE's rail and cards, the Mac's rows.
        let root = FileManager.default.currentDirectoryPath
        if let qml = try? String(contentsOfFile: root + "/Linux/kde/ui/SettingsPage.qml", encoding: .utf8) {
            for section in SettingsIndex.Section.allCases {
                expect(qml.contains("{ id: \"\(section.rawValue)\", title: \"\(section.title)\""), "the KDE rail lists \(section.title)")
                expect(qml.contains("area: \"\(section.rawValue)\""), "a KDE card sits in \(section.title)")
            }
            let also = qml.split(separator: "\n").filter { $0.contains("also: [") }.joined()
            for entry in SettingsIndex.entries(.linux) {
                expect(qml.contains("part: \"\(entry.part)\"") || also.contains("\"\(entry.part)\""), "KDE Settings can scroll to \(entry.part)")
            }
        }
        let mac = ["App/SettingsPage.swift", "App/GizmoView.swift"].compactMap { try? String(contentsOfFile: root + "/" + $0, encoding: .utf8) }.joined()
        if !mac.isEmpty {
            for entry in SettingsIndex.entries(.mac) {
                expect(mac.contains(".id(\"\(entry.part)\")"), "the Mac's Settings can scroll to \(entry.part)")
            }
        }
    }
}
