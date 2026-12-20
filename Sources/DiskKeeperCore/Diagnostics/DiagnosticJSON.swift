import Foundation

/// A JSON tree that keeps integers exact (addresses) and has a stable, deterministic encoding.
public enum DiagnosticJSON: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([DiagnosticJSON])
    case object([String: DiagnosticJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([DiagnosticJSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: DiagnosticJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d.isFinite ? d : 0)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Parses JSON text; nil when it is not valid JSON.
    public static func parse(_ data: Data) -> DiagnosticJSON? {
        guard let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return DiagnosticJSON(any: any)
    }

    init?(any: Any) {
        switch any {
        case is NSNull: self = .null
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) }
            else if CFNumberIsFloatType(n) { self = .double(n.doubleValue) }
            else { self = .int(n.int64Value) }
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.compactMap { DiagnosticJSON(any: $0) })
        case let o as [String: Any]: self = .object(o.compactMapValues { DiagnosticJSON(any: $0) })
        default: return nil
        }
    }

    public subscript(key: String) -> DiagnosticJSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        case .string(let s):
            // "2.4 sec": the leading number.
            let digits = s.prefix { $0.isNumber || $0 == "." }
            return Double(digits)
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return Int(exactly: i)
        case .double(let d): return Int(exactly: d)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    public var arrayValue: [DiagnosticJSON]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// Every string value (and nothing else) passes through `transform`.
    func mapStrings(_ transform: (String) -> String) -> DiagnosticJSON {
        switch self {
        case .string(let s): return .string(transform(s))
        case .array(let a): return .array(a.map { $0.mapStrings(transform) })
        case .object(let o): return .object(o.mapValues { $0.mapStrings(transform) })
        default: return self
        }
    }

    /// One step of shrinking: long strings are cut, long arrays keep their first elements, deep trees are cut.
    func shrunk(maxString: Int, maxArray: Int, maxDepth: Int, depth: Int = 0) -> DiagnosticJSON {
        switch self {
        case .string(let s): return s.count > maxString ? .string(String(s.prefix(maxString)) + "…") : self
        case .array(let a):
            if depth >= maxDepth { return .array([]) }
            return .array(a.prefix(maxArray).map { $0.shrunk(maxString: maxString, maxArray: maxArray, maxDepth: maxDepth, depth: depth + 1) })
        case .object(let o):
            if depth >= maxDepth { return .object([:]) }
            return .object(o.mapValues { $0.shrunk(maxString: maxString, maxArray: maxArray, maxDepth: maxDepth, depth: depth + 1) })
        default: return self
        }
    }
}
