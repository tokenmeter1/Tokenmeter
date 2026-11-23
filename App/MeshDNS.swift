import Foundation

/// A Tokenmeter service another machine announced on the local network, not (yet) in this machine's mesh.
struct MeshFound: Codable, Equatable, Identifiable, Sendable {
    /// The machine's id.
    var id: String
    var name: String
    /// Where its service listens, as "host:port": the address its announcement came from and the port it names.
    var address: String
    var version: String
    /// How many machines its mesh has, itself included (1 = it is alone).
    var members: Int
    /// When it was last heard, in seconds since 1970.
    var seen: Double
}

/// What Tokenmeter says and understands of multicast DNS (RFC 6762) and DNS service discovery (RFC 6763): a
/// service announces `<name>._tokenmeter._tcp.local` with its port, and a text record with its id, version and
/// how many machines its mesh has. Only the messages are made and read here; `MeshDiscovery` sends them.
///
/// Nothing is ever sent to one machine: an announcement and a question go to the multicast group every mDNS
/// program on the network listens to, and no address is tried to see what answers there.
enum MeshDNS {
    static let service = "_tokenmeter._tcp.local"
    static let services = "_services._dns-sd._udp.local"
    static let group = "224.0.0.251"
    static let port = 5353
    /// How long an announcement counts, in seconds.
    static let life: UInt32 = 120

    static let typeA: UInt16 = 1, typePTR: UInt16 = 12, typeTXT: UInt16 = 16, typeSRV: UInt16 = 33, typeANY: UInt16 = 255

    struct Record: Equatable {
        var name: String
        var type: UInt16
        var ttl: UInt32
        /// A PTR's or an SRV's target name.
        var target = ""
        var port = 0
        /// A text record's `key=value` strings.
        var text: [String: String] = [:]
        /// An A record's address, dotted.
        var address = ""
    }

    struct Message: Equatable {
        var response = false
        var questions: [Question] = []
        var records: [Record] = []
        struct Question: Equatable {
            var name: String
            var type: UInt16
        }
    }

    /// What a service says of itself.
    struct Announcement: Equatable {
        /// The machine's name, as people read it.
        var name: String
        var id: String
        var port: Int
        var version: String
        var members: Int
        /// This machine's addresses, dotted.
        var addresses: [String]

        /// The one label that names this service: the machine's name, kept to what a label holds.
        var instance: String {
            var label = name.replacingOccurrences(of: ".", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
            while label.utf8.count > 50 { label.removeLast() }
            // Two machines with one name still announce two services.
            return (label.isEmpty ? "Tokenmeter" : label) + " " + String(id.prefix(6))
        }
        /// A host name no other program on the machine answers for.
        var host: String { "tokenmeter-" + String(id.prefix(12)) + ".local" }
        var text: [String: String] { ["id": id, "n": name, "v": version, "m": String(members)] }
    }

    // MARK: Reading

    /// A name at `at`, following the pointers DNS compresses names with; lowercased, without the last dot.
    static func name(in bytes: [UInt8], at: inout Int) -> String? {
        var labels: [String] = []
        var index = at
        var jumped = false
        var jumps = 0
        while true {
            guard index < bytes.count else { return nil }
            let length = Int(bytes[index])
            if length == 0 {
                if !jumped { at = index + 1 }
                break
            }
            if length & 0xC0 == 0xC0 {
                guard index + 1 < bytes.count, jumps < 16 else { return nil }
                if !jumped { at = index + 2 }
                jumped = true
                jumps += 1
                index = (length & 0x3F) << 8 | Int(bytes[index + 1])
                continue
            }
            guard length < 64, index + 1 + length <= bytes.count else { return nil }
            labels.append(String(decoding: bytes[(index + 1)..<(index + 1 + length)], as: UTF8.self))
            index += 1 + length
            guard labels.count < 32 else { return nil }
        }
        return labels.joined(separator: ".").lowercased()
    }

    static func parse(_ bytes: [UInt8]) -> Message? {
        guard bytes.count >= 12 else { return nil }
        func word(_ at: Int) -> Int { Int(bytes[at]) << 8 | Int(bytes[at + 1]) }
        var message = Message(response: bytes[2] & 0x80 != 0)
        let questions = word(4), records = word(6) + word(8) + word(10)
        guard questions <= 64, records <= 256 else { return nil }
        var at = 12
        for _ in 0..<questions {
            guard let name = name(in: bytes, at: &at), at + 4 <= bytes.count else { return nil }
            message.questions.append(Message.Question(name: name, type: UInt16(word(at))))
            at += 4
        }
        for _ in 0..<records {
            guard let name = name(in: bytes, at: &at), at + 10 <= bytes.count else { return nil }
            let type = UInt16(word(at))
            let high = UInt32(word(at + 4)), low = UInt32(word(at + 6))
            let ttl = high << 16 | low
            let length = word(at + 8)
            let data = at + 10
            guard data + length <= bytes.count else { return nil }
            var record = Record(name: name, type: type, ttl: ttl)
            switch type {
            case typePTR:
                var inner = data
                record.target = self.name(in: bytes, at: &inner) ?? ""
            case typeSRV where length >= 7:
                record.port = word(data + 4)
                var inner = data + 6
                record.target = self.name(in: bytes, at: &inner) ?? ""
            case typeTXT:
                var inner = data
                while inner < data + length {
                    let count = Int(bytes[inner])
                    guard inner + 1 + count <= data + length else { break }
                    let entry = String(decoding: bytes[(inner + 1)..<(inner + 1 + count)], as: UTF8.self)
                    if let equals = entry.firstIndex(of: "=") {
                        record.text[String(entry[..<equals]).lowercased()] = String(entry[entry.index(after: equals)...])
                    }
                    inner += 1 + count
                }
            case typeA where length == 4:
                record.address = bytes[data..<(data + 4)].map { String($0) }.joined(separator: ".")
            default: break
            }
            message.records.append(record)
            at = data + length
        }
        return message
    }

    /// Whether a message asks who offers Tokenmeter's service (or which services there are).
    static func asks(_ message: Message) -> (service: Bool, services: Bool) {
        guard !message.response else { return (false, false) }
        let wanted = message.questions.filter { $0.type == typePTR || $0.type == typeANY }
        return (wanted.contains { $0.name == service }, wanted.contains { $0.name == services })
    }

    /// The Tokenmeter services a message announces, as heard from `source`, and the ids of the ones it says are
    /// going away. A service without an id in its text record isn't one of ours and is left out.
    static func found(in message: Message, from source: String, now: Double) -> (found: [MeshFound], gone: [String]) {
        guard message.response else { return ([], []) }
        var found: [MeshFound] = []
        var gone: [String] = []
        let suffix = "." + service
        for text in message.records where text.type == typeTXT && text.name.hasSuffix(suffix) {
            guard let id = text.text["id"], id.count >= 16, id.allSatisfy({ $0.isHexDigit }) else { continue }
            if text.ttl == 0 {
                gone.append(id)
                continue
            }
            guard let server = message.records.first(where: { $0.type == typeSRV && $0.name == text.name && $0.ttl > 0 }), server.port > 0 else { continue }
            let name = text.text["n"].flatMap { $0.isEmpty ? nil : $0 } ?? String(text.name.dropLast(suffix.count))
            found.append(MeshFound(id: id, name: String(name.prefix(80)), address: "\(source):\(server.port)", version: String((text.text["v"] ?? "").prefix(20)),
                                   members: max(1, Int(text.text["m"] ?? "") ?? 1), seen: now))
        }
        return (found, gone)
    }

    // MARK: Writing

    static func encoded(_ name: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for label in name.split(separator: ".") {
            let text = Array(label.utf8.prefix(63))
            bytes.append(UInt8(text.count))
            bytes += text
        }
        bytes.append(0)
        return bytes
    }

    /// The instance label is one label whatever it holds; the rest of the name follows it.
    private static func instanceName(_ announcement: Announcement) -> [UInt8] {
        let label = Array(announcement.instance.utf8.prefix(63))
        var bytes: [UInt8] = [UInt8(label.count)]
        bytes += label
        bytes += encoded(service)
        return bytes
    }

    private static func word(_ value: Int) -> [UInt8] { [UInt8((value >> 8) & 0xff), UInt8(value & 0xff)] }

    private static func record(_ name: [UInt8], _ type: UInt16, ttl: UInt32, unique: Bool, _ data: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = name
        bytes += word(Int(type))
        bytes += word(unique ? 0x8001 : 0x0001)
        bytes += word(Int(ttl >> 16))
        bytes += word(Int(ttl & 0xffff))
        bytes += word(data.count)
        bytes += data
        return bytes
    }

    /// The question every Tokenmeter service answers: who offers `_tokenmeter._tcp`?
    static func query() -> [UInt8] {
        var bytes: [UInt8] = [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        bytes += encoded(service)
        bytes += word(Int(typePTR))
        bytes += word(1)
        return bytes
    }

    /// The announcement as a response: the service, where it listens, its text and its addresses. With `ttl` 0
    /// it says the service is going away.
    static func response(_ announcement: Announcement, ttl: UInt32 = life, listing: Bool = false) -> [UInt8] {
        let instance = instanceName(announcement)
        let host = encoded(announcement.host)
        var records: [[UInt8]] = []
        if listing { records.append(record(encoded(services), typePTR, ttl: ttl, unique: false, encoded(service))) }
        records.append(record(encoded(service), typePTR, ttl: ttl, unique: false, instance))
        var server: [UInt8] = [0, 0, 0, 0]
        server += word(announcement.port)
        server += host
        records.append(record(instance, typeSRV, ttl: ttl, unique: true, server))
        var text: [UInt8] = []
        for (key, value) in announcement.text.sorted(by: { $0.key < $1.key }) {
            let entry = Array("\(key)=\(value)".utf8.prefix(255))
            text.append(UInt8(entry.count))
            text += entry
        }
        records.append(record(instance, typeTXT, ttl: ttl, unique: true, text))
        for address in announcement.addresses.prefix(8) {
            let parts = address.split(separator: ".").compactMap { UInt8($0) }
            guard parts.count == 4 else { continue }
            records.append(record(host, typeA, ttl: ttl, unique: true, parts))
        }
        var bytes: [UInt8] = [0, 0, 0x84, 0, 0, 0]
        bytes += word(records.count)
        bytes += [0, 0, 0, 0]
        for record in records { bytes += record }
        return bytes
    }
}
