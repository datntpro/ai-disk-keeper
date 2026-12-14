import Darwin
import Foundation

/// Lists local model weights, one item per model: Ollama (`~/.ollama/models`, or `OLLAMA_MODELS`), the Hugging Face
/// hub cache (`models--Org--Name` folders, or `HF_HUB_CACHE` / `HF_HOME`) with its legacy `transformers` cache, and
/// LM Studio (`~/.lmstudio/models`, `~/.cache/lm-studio/models`, folders `publisher/model`).
///
/// Read-only and report-only in spirit: it never writes, renames or deletes. Weights are expensive to fetch again, so
/// every item is Review (never Safe, so never bulk-selectable; `.modelWeights` is also a never-bulk category).
/// Cleanup is only what the engine already does for any item:
/// - Hugging Face and LM Studio: the model folder goes to the Trash (`.trash`), ticked one by one.
/// - Ollama: `.none` (report only). Its blobs are shared between models and indexed by manifests, so moving files
///   would corrupt the store; `ollama rm <name>` is the right tool. shortcut: no allowlisted `ollama rm` spec yet,
///   add one in `ToolCommandRegistry` when per-model removal is wanted.
///
/// shortcut: LM Studio's custom models folder (a setting inside the app) is not read; only the two default
/// locations. The legacy Hugging Face `transformers` cache is one item (its files are hash-named, not per model).
public struct ModelWeightsScanner: Scanner {
    public enum RuleID {
        public static let ollama = "models.ollama"
        public static let huggingFace = "models.huggingface"
        public static let huggingFaceLegacy = "models.huggingface.legacy"
        public static let lmStudio = "models.lmstudio"
    }

    public static let ruleIDPrefix = "models."
    /// shortcut: assumes a 100 Mbit/s link (12.5 MB/s); not measured. Only used for the "~N min" wording.
    public static let assumedBytesPerSecond: Int64 = 12_500_000
    static let maxManifestBytes = 1 << 20
    static let maxManifestDepth = 6

    public let id = "models.weights"
    private let environment: PathEnvironment

    public init(environment: PathEnvironment) { self.environment = environment }

    public static func live(environment: PathEnvironment) -> ModelWeightsScanner { ModelWeightsScanner(environment: environment) }

    /// Whole minutes to download `bytes` (at least 1).
    public static func fetchMinutes(bytes: Int64) -> Int {
        max(1, Int((max(0, bytes) + assumedBytesPerSecond * 60 - 1) / (assumedBytesPerSecond * 60)))
    }

    /// The item's English `explanation`. The UI recomputes the minutes from the item's size to translate it.
    public static func explanation(bytes: Int64) -> String {
        "Model file; re-downloadable, ~\(fetchMinutes(bytes: bytes)) min to fetch"
    }

    /// English name of the legacy Hugging Face cache item; the UI translates it (`ModelWeightsTexts`).
    public static let huggingFaceLegacyName = "transformers (legacy cache)"

    public func scan(context: ScanContext, sink: ScanSink) async throws {
        try await scanOllama(context, sink)
        try await scanHuggingFace(context, sink)
        try await scanLMStudio(context, sink)
    }

    // MARK: Ollama

    private struct OllamaModel {
        let path: String
        let name: String
        let digests: Set<String>
        let modified: Date?
    }

    private var ollamaRoot: String { Self.absoluteVariable("OLLAMA_MODELS", environment) ?? environment.home + "/.ollama/models" }

    private func scanOllama(_ context: ScanContext, _ sink: ScanSink) async throws {
        let root = ollamaRoot
        let manifests = root + "/manifests"
        guard Self.isDirectory(manifests) else { return }
        var models: [OllamaModel] = []
        for path in Self.regularFiles(under: manifests, maxDepth: Self.maxManifestDepth).sorted() {
            try Task.checkCancellation()
            var st = stat()
            guard lstat(path, &st) == 0, st.st_uid == context.userID, context.pathGuard.check(path).isAllowed,
                  let digests = Self.manifestDigests(path) else { continue }
            let rel = String(path.dropFirst(manifests.count + 1))
            models.append(OllamaModel(path: path, name: Self.ollamaName(relativePath: rel), digests: digests,
                                      modified: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))))
        }
        // A blob several models point at is counted in each model's size but is freed only with the last of them.
        var users: [String: Int] = [:]
        for m in models { for d in m.digests { users[d, default: 0] += 1 } }
        // For totals, a shared blob is counted once: on the first model by name (ties by path).
        var counted: Set<String> = []
        for m in models.sorted(by: { ($0.name, $0.path) < ($1.name, $1.path) }) {
            try Task.checkCancellation()
            var allocated: Int64 = 0, logical: Int64 = 0, unique: Int64 = 0, once: Int64 = 0, files = 0
            for d in m.digests.sorted() {
                var bs = stat()
                guard lstat(root + "/blobs/" + d.replacingOccurrences(of: ":", with: "-"), &bs) == 0,
                      (bs.st_mode & S_IFMT) == S_IFREG else { continue }
                let a = Int64(bs.st_blocks) * 512
                allocated += a; logical += Int64(bs.st_size); files += 1
                if users[d] == 1 { unique += a }
                if counted.insert(d).inserted { once += a }
            }
            await sink.item(ScanItem(
                url: URL(fileURLWithPath: m.path), displayName: m.name, tool: .ollama, category: .modelWeights,
                sizeAllocated: allocated, sizeLogical: logical, fileCount: files, lastModified: m.modified,
                tier: .review, explanation: Self.explanation(bytes: allocated), ruleID: RuleID.ollama,
                cleanupMethod: CleanupMethod.none, reclaimableBytes: unique, countedBytes: once))
        }
    }

    /// `registry.ollama.ai/library/llama3/latest` -> `llama3:latest`; `…/user/model/7b` -> `user/model:7b`;
    /// another registry host is kept as a prefix.
    static func ollamaName(relativePath rel: String) -> String {
        let parts = rel.split(separator: "/").map(String.init)
        guard parts.count >= 2, let tag = parts.last else { return rel }
        var path = Array(parts.dropLast())
        if path.count >= 3, path[0] == "registry.ollama.ai" { path.removeFirst() }
        if path.count == 2, path[0] == "library" { path.removeFirst() }
        return path.joined(separator: "/") + ":" + tag
    }

    /// The `sha256:<64 hex>` digests of the config and layers. Anything else (a manifest we cannot parse, a digest
    /// that is not exactly that shape) is dropped, so a hostile manifest cannot point us at another file.
    static func manifestDigests(_ path: String) -> Set<String>? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= maxManifestBytes else { return nil }
        var data = Data(count: Int(st.st_size))
        let n = data.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard n == Int(st.st_size), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var refs = (json["layers"] as? [[String: Any]]) ?? []
        if let config = json["config"] as? [String: Any] { refs.append(config) }
        let digests = refs.compactMap { $0["digest"] as? String }.filter(isSHA256Digest)
        return digests.isEmpty ? nil : Set(digests)
    }

    static func isSHA256Digest(_ s: String) -> Bool {
        guard s.hasPrefix("sha256:") else { return false }
        let hex = s.utf8.dropFirst(7)
        return hex.count == 64 && hex.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    // MARK: Hugging Face

    private var huggingFaceHome: String {
        Self.absoluteVariable("HF_HOME", environment)
            ?? (Self.absoluteVariable("XDG_CACHE_HOME", environment) ?? environment.home + "/.cache") + "/huggingface"
    }

    private var huggingFaceHub: String { Self.absoluteVariable("HF_HUB_CACHE", environment) ?? huggingFaceHome + "/hub" }

    private func scanHuggingFace(_ context: ScanContext, _ sink: ScanSink) async throws {
        let hub = huggingFaceHub
        if Self.isDirectory(hub) {
            for name in Self.childNames(of: hub).sorted() where name.hasPrefix("models--") && name.count > 8 {
                try Task.checkCancellation()
                let display = String(name.dropFirst(8)).replacingOccurrences(of: "--", with: "/")
                try await emitFolder(hub + "/" + name, display: display, tool: .huggingFace,
                                     ruleID: RuleID.huggingFace, context, sink)
            }
        }
        // The legacy cache from before the hub layout: hash-named files, so it is one item.
        try await emitFolder(huggingFaceHome + "/transformers", display: Self.huggingFaceLegacyName, tool: .huggingFace,
                             ruleID: RuleID.huggingFaceLegacy, context, sink)
    }

    // MARK: LM Studio

    private func scanLMStudio(_ context: ScanContext, _ sink: ScanSink) async throws {
        var seen = Set<String>()
        for root in [environment.home + "/.lmstudio/models", environment.home + "/.cache/lm-studio/models"] {
            // The same folder reached by two names (one symlinked to the other) is listed once.
            guard Self.isDirectory(root), let real = Self.realpath(root), seen.insert(real).inserted else { continue }
            for publisher in Self.childNames(of: root).sorted() where !publisher.hasPrefix(".") {
                guard Self.isRealDirectory(root + "/" + publisher) else { continue }
                for model in Self.childNames(of: root + "/" + publisher).sorted() where !model.hasPrefix(".") {
                    try Task.checkCancellation()
                    try await emitFolder(root + "/" + publisher + "/" + model, display: publisher + "/" + model,
                                         tool: .lmStudio, ruleID: RuleID.lmStudio, context, sink)
                }
            }
        }
    }

    // MARK: Shared

    /// One model folder as one Trash-able item. Skips symlinks, folders owned by someone else, protected paths and empty folders.
    private func emitFolder(_ path: String, display: String, tool: ToolID, ruleID: String,
                            _ context: ScanContext, _ sink: ScanSink) async throws {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == context.userID,
              context.pathGuard.check(path).isAllowed,
              let size = try? await context.size(URL(fileURLWithPath: path)) else { return }
        try Task.checkCancellation()
        guard size.fileCount > 0 else { return }
        let reclaim = ScanItem.reclaim(from: size)
        await sink.item(ScanItem(
            url: URL(fileURLWithPath: path), displayName: display, tool: tool, category: .modelWeights,
            sizeAllocated: size.allocatedBytes, sizeLogical: size.logicalBytes, fileCount: size.fileCount,
            lastModified: size.newestModification, tier: .review, explanation: Self.explanation(bytes: size.allocatedBytes),
            ruleID: ruleID, cleanupMethod: .trash, reclaimableBytes: reclaim.bytes, reclaimIsEstimate: reclaim.estimate))
    }

    /// An environment override, only when it is an absolute path.
    static func absoluteVariable(_ name: String, _ env: PathEnvironment) -> String? {
        guard let v = env.variables[name], v.hasPrefix("/"), !v.utf8.contains(0) else { return nil }
        let p = PathNormalization.lexical(v)
        return p == "/" ? nil : p
    }

    /// A directory, or a symlink to one (a models folder moved to another disk is common).
    static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func isRealDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func realpath(_ path: String) -> String? {
        guard let p = Darwin.realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Regular files below `dir` (symlinks are never followed), at most `maxDepth` folders deep.
    static func regularFiles(under dir: String, maxDepth: Int) -> [String] {
        guard maxDepth > 0 else { return [] }
        var out: [String] = []
        for name in childNames(of: dir) {
            let path = dir + "/" + name
            var st = stat()
            guard lstat(path, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFREG: if !name.hasPrefix(".") { out.append(path) }
            case S_IFDIR: out += regularFiles(under: path, maxDepth: maxDepth - 1)
            default: break
            }
        }
        return out
    }

    static func childNames(of dir: String) -> [String] { DerivedDataScanner.childNames(of: dir) }
}
