import Foundation

/// One process line of `nettop -P -L 1 -x -J bytes_in,bytes_out`: cumulative byte counters since its flows opened.
public struct NettopRow: Sendable, Hashable {
    public let pid: Int32
    /// As nettop prints it: cut to 15 characters, may contain spaces, dots or commas.
    public let name: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(pid: Int32, name: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.pid = pid
        self.name = name
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// Parses `<name>.<pid>,<in>,<out>,` lines. Never throws: anything else (header, blank, bad numbers) is skipped.
public enum NettopParser {
    public static func parse(_ data: Data) -> [NettopRow] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap(row)
    }

    private static func row(_ line: Substring) -> NettopRow? {
        // Split at the last three commas, so a comma in the name stays in the name.
        let parts = line.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[parts.count - 1].isEmpty,
              let bytesIn = UInt64(parts[parts.count - 3]), let bytesOut = UInt64(parts[parts.count - 2]) else { return nil }
        let head = parts.dropLast(3).joined(separator: ",")
        guard let dot = head.lastIndex(of: ".") else { return nil }
        let digits = head[head.index(after: dot)...]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let pid = Int32(digits) else { return nil }
        let name = head[..<dot].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return NettopRow(pid: pid, name: name, bytesIn: bytesIn, bytesOut: bytesOut)
    }
}
