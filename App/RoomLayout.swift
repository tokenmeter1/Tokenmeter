import Foundation

/// The Machine Room as its owner arranged it. The campus keeps its plan (this machine in front, a road across
/// each plot, a door on the road for every building), so what can be arranged is who stands where on it: which
/// connected machine has which plot, and the order of the buildings along a machine's roads. Dragging one
/// onto another makes the two trade places; the arrangement is kept on the machine it was made on.
struct RoomLayout: Codable, Equatable {
    /// The connected machines, in the order their plots are handed out. This machine always stands in front.
    var plots: [String] = []
    /// For each machine, its buildings in the order they stand along its roads.
    var buildings: [String: [String]] = [:]

    /// Nothing was arranged: the campus stands as the monitor lists it.
    var isEmpty: Bool { plots.isEmpty && buildings.isEmpty }

    /// The campus with its plots and buildings in the arranged order. A machine or a building that isn't in
    /// the arrangement (it came later) stands after the ones that are, and one server's models stay together.
    func arranged(_ campus: CampusState) -> CampusState {
        guard !isEmpty else { return campus }
        var found = campus
        // The connected machines trade places among themselves; this machine keeps its own.
        let places = campus.plots.indices.filter { campus.plots[$0].remote }
        let machines = Self.ordered(places.map { campus.plots[$0] }, by: plots)
        for (place, plot) in zip(places, machines) { found.plots[place] = plot }
        // A machine's buildings trade places among themselves too.
        for plot in campus.plots {
            guard let saved = buildings[plot.id] else { continue }
            let places = campus.facilities.indices.filter { campus.facilities[$0].machineID == plot.id }
            let standing = Self.together(Self.ordered(places.map { campus.facilities[$0] }, by: saved))
            for (place, facility) in zip(places, standing) { found.facilities[place] = facility }
        }
        return found
    }

    /// Makes two machines, or two buildings on one machine, trade places. A building that shares its server
    /// with others moves with them, unless it trades places with one of them. False when the two can't trade:
    /// this machine stays in front, and a building stays on its own machine.
    mutating func move(_ id: String, onto target: String, in campus: CampusState) -> Bool {
        guard id != target else { return false }
        let now = arranged(campus)
        if let from = now.plots.first(where: { $0.id == id }) {
            guard from.remote, now.plots.contains(where: { $0.id == target && $0.remote }) else { return false }
            var order = now.plots.filter(\.remote).map(\.id)
            guard let first = order.firstIndex(of: id), let second = order.firstIndex(of: target) else { return false }
            order.swapAt(first, second)
            plots = order
            return true
        }
        guard let from = now.facilities.first(where: { $0.id == id }),
              let to = now.facilities.first(where: { $0.id == target }), from.machineID == to.machineID else { return false }
        let standing = now.facilities(on: from.machineID)
        if !from.group.isEmpty, from.group == to.group {
            // Two models of one server: only the two of them move.
            var order = standing.map(\.id)
            guard let first = order.firstIndex(of: id), let second = order.firstIndex(of: target) else { return false }
            order.swapAt(first, second)
            buildings[from.machineID] = order
            return true
        }
        // Otherwise a server moves whole, with every model it holds.
        var servers: [[FacilityState]] = []
        for facility in standing {
            if let last = servers.last?.last, !facility.group.isEmpty, last.group == facility.group {
                servers[servers.count - 1].append(facility)
            } else {
                servers.append([facility])
            }
        }
        guard let first = servers.firstIndex(where: { $0.contains { $0.id == id } }),
              let second = servers.firstIndex(where: { $0.contains { $0.id == target } }), first != second else { return false }
        servers.swapAt(first, second)
        buildings[from.machineID] = servers.flatMap { $0 }.map(\.id)
        return true
    }

    /// The ones the arrangement names, in its order, then the rest as they came.
    private static func ordered<Item: Identifiable>(_ items: [Item], by saved: [String]) -> [Item] where Item.ID == String {
        var rank: [String: Int] = [:]
        for (index, id) in saved.enumerated() where rank[id] == nil { rank[id] = index }
        let named = items.filter { rank[$0.id] != nil }.sorted { (rank[$0.id] ?? 0) < (rank[$1.id] ?? 0) }
        return named + items.filter { rank[$0.id] == nil }
    }

    /// One server's models side by side, where the first of them stands: they share a pad on the campus.
    private static func together(_ facilities: [FacilityState]) -> [FacilityState] {
        var found: [FacilityState] = []
        var placed: Set<String> = []
        for facility in facilities {
            if facility.group.isEmpty {
                found.append(facility)
            } else if placed.insert(facility.group).inserted {
                found += facilities.filter { $0.group == facility.group }
            }
        }
        return found
    }
}

/// The arrangement this machine keeps, in its preferences.
@MainActor
final class RoomLayoutStore {
    static let shared = RoomLayoutStore()
    static let key = "machineRoomLayout"

    private(set) var layout: RoomLayout

    private init() {
        layout = Prefs.defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RoomLayout.self, from: $0) }
            ?? RoomLayout()
    }

    /// Whether anything was arranged, so the page can offer to put it back.
    var isArranged: Bool { !layout.isEmpty }

    func arranged(_ campus: CampusState) -> CampusState { layout.arranged(campus) }

    /// Makes the two trade places and keeps it; false when they can't.
    func move(_ id: String, onto target: String, in campus: CampusState) -> Bool {
        guard layout.move(id, onto: target, in: campus) else { return false }
        save()
        // The background service keeps the arrangement too, for when it answers the page.
        if ServiceLink.isClient {
            ServiceLink.change("POST", "/room/layout", json: ["move": id, "onto": target, "at": campus.at.timeIntervalSince1970])
        }
        return true
    }

    /// Back to the campus as the monitor lists it.
    func reset() {
        layout = RoomLayout()
        if ServiceLink.isClient { ServiceLink.change("POST", "/room/layout", json: ["reset": true]) }
        Prefs.defaults.removeObject(forKey: Self.key)
        Prefs.defaults.synchronize()
    }

    private func save() {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard let data = try? JSONEncoder().encode(layout) else { return }
        Prefs.defaults.set(data, forKey: Self.key)
        Prefs.defaults.synchronize()
    }
}
