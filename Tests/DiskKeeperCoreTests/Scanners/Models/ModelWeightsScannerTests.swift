import Darwin
import XCTest
@testable import DiskKeeperCore

/// FixtureHome only: no real model folders are read.
final class ModelWeightsScannerTests: XCTestCase {
    private func scan(_ f: FixtureHome) async throws -> [ScanItem] {
        let ctx = ScanContext(environment: f.env, pathGuard: try ScanGuard(environment: f.env, protectPatterns: []),
                              maxConcurrentSizing: 2)
        let c = ItemCollector()
        try await ModelWeightsScanner.live(environment: f.env).scan(context: ctx, sink: c.sink)
        let warnings = await c.warnings
        XCTAssertTrue(warnings.isEmpty)
        return await c.items.sorted { $0.path < $1.path }
    }

    private func digest(_ c: Character) -> String { "sha256:" + String(repeating: c, count: 64) }

    /// An Ollama store: manifest at `manifests/<rel>` naming `layers` (digest -> blob bytes). Blobs are written once.
    private func ollama(_ f: FixtureHome, _ rel: String, layers: [(String, Int)], base: String = ".ollama/models") throws {
        let json: [String: Any] = [
            "schemaVersion": 2,
            "config": ["digest": layers[0].0, "size": layers[0].1],
            "layers": layers.dropFirst().map { ["digest": $0.0, "size": $0.1] },
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let path = f.abs("\(base)/manifests/\(rel)")
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: data))
        for (d, n) in layers {
            let blob = "\(base)/blobs/" + d.replacingOccurrences(of: ":", with: "-")
            if !FileManager.default.fileExists(atPath: f.abs(blob)) { try f.file(blob, bytes: n) }
        }
    }

    func testAbsentFoldersGiveNothingAndNoWarning() async throws {
        let items = try await scan(try FixtureHome())
        XCTAssertTrue(items.isEmpty)
    }

    func testOllamaReportsEachModelAndCountsSharedBlobsOnce() async throws {
        let f = try FixtureHome()
        let shared = (digest("a"), 20_000)
        try ollama(f, "registry.ollama.ai/library/llama3/latest", layers: [(digest("c"), 100), shared, (digest("d"), 50_000)])
        try ollama(f, "registry.ollama.ai/library/llama3/8b", layers: [(digest("e"), 100), shared])
        try ollama(f, "registry.ollama.ai/someone/tool-model/7b", layers: [(digest("f"), 100), (digest("1"), 30_000)])
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName).sorted(), ["llama3:8b", "llama3:latest", "someone/tool-model:7b"])
        let latest = try XCTUnwrap(items.first { $0.displayName == "llama3:latest" })
        let small = try XCTUnwrap(items.first { $0.displayName == "llama3:8b" })
        XCTAssertEqual(latest.sizeLogical, 100 + 20_000 + 50_000)
        XCTAssertEqual(latest.fileCount, 3)
        // The shared layer is in both sizes, but frees nothing until its last user goes.
        XCTAssertGreaterThan(small.sizeAllocated, small.reclaimableBytes ?? .max)
        XCTAssertLessThan(try XCTUnwrap(latest.reclaimableBytes), latest.sizeAllocated)
        XCTAssertTrue(items.allSatisfy { $0.tool == .ollama && $0.ruleID == "models.ollama" })
        XCTAssertTrue(items.allSatisfy { $0.cleanupMethod == CleanupMethod.none }, "Ollama is report-only")
    }

    func testOllamaModelsEnvOverrideAndHostileDigestIsIgnored() async throws {
        let f = try FixtureHome()
        f.env.variables["OLLAMA_MODELS"] = f.abs("elsewhere/models")
        try ollama(f, "registry.ollama.ai/library/m/latest", layers: [(digest("a"), 10), (digest("b"), 20)], base: "elsewhere/models")
        // A digest that tries to leave the blobs folder must never be followed; with no valid digest the manifest is skipped.
        let evil = f.abs("elsewhere/models/manifests/registry.ollama.ai/library/evil/latest")
        try FileManager.default.createDirectory(atPath: (evil as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let body = #"{"layers":[{"digest":"sha256:../../../../etc/hosts"}]}"#
        XCTAssertTrue(FileManager.default.createFile(atPath: evil, contents: Data(body.utf8)))
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName), ["m:latest"])
    }

    func testHuggingFaceHubIsPerRepoAndSizedWithoutFollowingSymlinks() async throws {
        let f = try FixtureHome()
        let hub = ".cache/huggingface/hub"
        try f.file("\(hub)/models--Org--Big/blobs/aaa", bytes: 50_000)
        try f.symlink("\(hub)/models--Org--Big/snapshots/rev1/model.bin", to: f.abs("\(hub)/models--Org--Big/blobs/aaa"))
        try f.file("\(hub)/models--gpt2/blobs/bbb", bytes: 8_000)
        try f.file("\(hub)/datasets--Org--Data/blobs/ccc", bytes: 9_000)
        try f.file("\(hub)/.locks/models--Org--Big/x.lock", bytes: 1)
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName).sorted(), ["Org/Big", "gpt2"])
        let big = try XCTUnwrap(items.first { $0.displayName == "Org/Big" })
        XCTAssertEqual(big.sizeLogical, 50_000, "the symlink must not count the blob twice")
        XCTAssertEqual(big.tool, .huggingFace)
        XCTAssertEqual(big.ruleID, "models.huggingface")
        XCTAssertEqual(big.cleanupMethod, .trash)
    }

    func testHuggingFaceEnvOverridesAndLegacyCache() async throws {
        let f = try FixtureHome()
        f.env.variables["HF_HOME"] = f.abs("hfhome")
        try f.file("hfhome/hub/models--A--B/blobs/x", bytes: 4_000)
        try f.file("hfhome/transformers/0123abcd", bytes: 6_000)
        try f.file(".cache/huggingface/hub/models--ignored--Repo/blobs/y", bytes: 4_000)
        var items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName).sorted(), ["A/B", "transformers (legacy cache)"])
        XCTAssertEqual(items.first { $0.ruleID == "models.huggingface.legacy" }?.sizeLogical, 6_000)

        f.env.variables["HF_HUB_CACHE"] = f.abs("custom-hub")
        try f.file("custom-hub/models--C--D/blobs/z", bytes: 1_000)
        items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName).sorted(), ["C/D", "transformers (legacy cache)"])
    }

    func testRelativeOrEmptyEnvOverridesAreIgnored() async throws {
        let f = try FixtureHome()
        f.env.variables["HF_HOME"] = "relative/path"
        f.env.variables["OLLAMA_MODELS"] = ""
        try f.file(".cache/huggingface/hub/models--A--B/blobs/x", bytes: 100)
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName), ["A/B"])
    }

    func testLMStudioListsPublisherModelFoldersFromBothLocations() async throws {
        let f = try FixtureHome()
        try f.file(".lmstudio/models/lmstudio-community/Llama-3-8B-GGUF/llama.Q4.gguf", bytes: 30_000)
        try f.file(".lmstudio/models/lmstudio-community/Llama-3-8B-GGUF/README.md", bytes: 10)
        try f.file(".lmstudio/models/TheBloke/Mistral-GGUF/m.gguf", bytes: 12_000)
        try f.file(".cache/lm-studio/models/old-pub/Old-Model/o.gguf", bytes: 5_000)
        try f.file(".lmstudio/models/.hidden/Skip/s.gguf", bytes: 5)
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName).sorted(), ["TheBloke/Mistral-GGUF", "lmstudio-community/Llama-3-8B-GGUF", "old-pub/Old-Model"])
        let llama = try XCTUnwrap(items.first { $0.displayName.hasSuffix("Llama-3-8B-GGUF") })
        XCTAssertEqual(llama.sizeLogical, 30_010)
        XCTAssertEqual(llama.tool, .lmStudio)
        XCTAssertEqual(llama.cleanupMethod, .trash)
    }

    func testSameLMStudioFolderReachedByTwoNamesIsListedOnce() async throws {
        let f = try FixtureHome()
        try f.file(".lmstudio/models/pub/Model/m.gguf", bytes: 1_000)
        try f.symlink(".cache/lm-studio", to: f.abs(".lmstudio"))
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName), ["pub/Model"])
    }

    func testSymlinkedModelFolderIsSkipped() async throws {
        let f = try FixtureHome()
        try f.file("Documents/personal/notes.bin", bytes: 1_000)
        try f.file(".lmstudio/models/pub/Real/m.gguf", bytes: 1_000)
        try f.symlink(".lmstudio/models/pub/Linked", to: f.abs("Documents/personal"))
        try f.symlink(".cache/huggingface/hub/models--X--Linked", to: f.abs("Documents/personal"))
        let items = try await scan(f)
        XCTAssertEqual(items.map(\.displayName), ["pub/Real"])
    }

    func testEveryModelIsReviewNeverBulkSelectableAndExplained() async throws {
        let f = try FixtureHome()
        try ollama(f, "registry.ollama.ai/library/m/latest", layers: [(digest("a"), 10), (digest("b"), 20)])
        try f.file(".cache/huggingface/hub/models--A--B/blobs/x", bytes: 4_000)
        try f.file(".lmstudio/models/p/m/m.gguf", bytes: 4_000)
        let items = try await scan(f)
        XCTAssertEqual(items.count, 3)
        for i in items {
            XCTAssertEqual(i.tier, .review, i.path)
            XCTAssertEqual(i.category, .modelWeights)
            XCTAssertFalse(i.isBulkSelectable, i.path)
            XCTAssertEqual(i.explanation, "Model file; re-downloadable, ~1 min to fetch")
        }
        XCTAssertFalse(items.first { $0.tool == .ollama }?.isSelectable ?? true)
        XCTAssertTrue(items.filter { $0.tool != .ollama }.allSatisfy(\.isSelectable))
    }

    func testFetchMinutesRoundsUpAndNeverBelowOne() {
        XCTAssertEqual(ModelWeightsScanner.fetchMinutes(bytes: 0), 1)
        XCTAssertEqual(ModelWeightsScanner.fetchMinutes(bytes: 750_000_000), 1)
        XCTAssertEqual(ModelWeightsScanner.fetchMinutes(bytes: 750_000_001), 2)
        XCTAssertEqual(ModelWeightsScanner.fetchMinutes(bytes: 4_000_000_000), 6)
    }

    func testScanLeavesTheFilesUntouched() async throws {
        let f = try FixtureHome()
        try ollama(f, "registry.ollama.ai/library/m/latest", layers: [(digest("a"), 10), (digest("b"), 20)])
        try f.file(".cache/huggingface/hub/models--A--B/blobs/x", bytes: 4_000)
        try f.file(".lmstudio/models/p/m/m.gguf", bytes: 4_000)
        let before = try f.snapshot()
        _ = try await scan(f)
        XCTAssertEqual(try f.snapshot(), before)
    }

    func testBuiltInScannersIncludeIt() {
        XCTAssertTrue(BuiltInScanners.live(environment: .current()).contains { $0.id == "models.weights" })
    }
}
