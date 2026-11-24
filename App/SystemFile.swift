#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// Reads small system files such as /proc/stat, /proc/meminfo or a /sys attribute with plain open/read calls.
///
/// Foundation's `String(contentsOfFile:)` and `FileManager.contents(atPath:)` size their buffer from the file's
/// reported length. Files under /proc report a length of 0 (or one that no longer holds by the time they are read)
/// and their text changes between reads, and on Linux that has crashed the service inside Foundation with a fatal
/// error in `UnsafeMutablePointer.initialize(from:count:)`. Reading in fixed chunks until end of file never trusts
/// the length.
enum SystemFile {
    /// Larger than any /proc or /sys file this app reads; anything past it is left out.
    static let limit = 8 << 20

    /// The file's bytes, or nil when it can't be opened or read.
    static func data(_ path: String) -> Data? {
        #if os(Windows)
        // Windows has no files of this kind: an ordinary file is read whole.
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return data.count > limit ? data.prefix(limit) : data
        #else
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var result = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while result.count < limit {
            let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                result.append(contentsOf: chunk[0..<count])
            } else if count == 0 {
                break
            } else if errno != EINTR {
                return nil
            }
        }
        return result
        #endif
    }

    /// The file's text; bytes that aren't UTF-8 become U+FFFD instead of failing the read.
    static func text(_ path: String) -> String? {
        data(path).map { String(decoding: $0, as: UTF8.self) }
    }
}
