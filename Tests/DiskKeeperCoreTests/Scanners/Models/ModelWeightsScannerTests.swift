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

    func testSharedBlobIsCountedOnceInAggregateTotals() async throws {
        let f = try FixtureHome()
        let shared = (digest("a"), 20_000)
        try ollama(f, "registry.ollama.ai/library/llama3/latest", layers: [(digest("c"), 100), shared, (digest("d"), 50_000)])
        try ollama(f, "registry.ollama.ai/library/llama3/8b", layers: [(digest("e"), 100), shared])
        let items = try await scan(f)
        XCTAssertEqual(items.count, 2)
        let blobs = ["c", "a", "d", "e"].map { c -> Int64 in
            var st = stat()
            XCTAssertEqual(lstat(f.abs(".ollama/models/blobs/sha256-" + String(repeating: c, count: 64)), &st), 0)
            return Int64(st.st_blocks) * 512
        }
        let store = blobs.reduce(0, +)
        // Rows keep the full model size (the shared blob is in both)...
        XCTAssertGreaterThan(items.reduce(0) { $0 + $1.sizeAllocated }, store)
        // ...but the aggregate counts it once: the sum equals the blob store.
        XCTAssertEqual(items.reduce(0) { $0 + $1.countedBytes }, store)
        // Counted on the first model by name ("llama3:8b"); the other carries only what is not already counted.
        let eight = try XCTUnwrap(items.first { $0.displayName == "llama3:8b" })
        XCTAssertEqual(eight.countedBytes, eight.sizeAllocated)
        // What deleting everything unique would free is the sum of the unique blobs.
        XCTAssertEqual(items.reduce(0) { $0 + ($1.reclaimableBytes ?? 0) }, blobs[0] + blobs[2] + blobs[3])
        var usage = UsageTotals()
        items.forEach { usage.add($0) }
        XCTAssertEqual(usage.allocatedBytes, store)
    }

    func testThreeModelsSharingOneBlobCountItOnce() async throws {
        let f = try FixtureHome()
        let shared = (digest("a"), 40_000)
        try ollama(f, "registry.ollama.ai/library/m/a", layers: [(digest("1"), 100), shared])
        try ollama(f, "registry.ollama.ai/library/m/b", layers: [(digest("2"), 100), shared])
        try ollama(f, "registry.ollama.ai/library/m/c", layers: [(digest("3"), 100), shared, (digest("4"), 9_000)])
        let items = try await scan(f)
        XCTAssertEqual(items.count, 3)
        var store: Int64 = 0
        for c in ["a", "1", "2", "3", "4"] {
            var st = stat()
            XCTAssertEqual(lstat(f.abs(".ollama/models/blobs/sha256-" + String(repeating: Character(c), count: 64)), &st), 0)
            store += Int64(st.st_blocks) * 512
        }
        XCTAssertEqual(items.reduce(0) { $0 + $1.countedBytes }, store)
        let carrying = items.filter { $0.countedBytes == $0.sizeAllocated }
        XCTAssertEqual(carrying.map(\.displayName), ["m:a"], "only the first model by name carries the shared blob")
        XCTAssertTrue(items.filter { $0.displayName != "m:a" }.allSatisfy { $0.countedBytes < $0.sizeAllocated })
    }

    func testCountedBytesRoundTripsAndOldCachesDecode() throws {
        let item = ScanItem(url: URL(fileURLWithPath: "/m"), displayName: "m", tool: .ollama, category: .modelWeights,
                            sizeAllocated: 100, sizeLogical: 100, fileCount: 1, lastModified: nil, tier: .review,
                            explanation: "x", ruleID: "models.ollama", cleanupMethod: CleanupMethod.none, countedBytes: 40)
        let back = try JSONDecoder().decode(ScanItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back.countedBytes, 40)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
        json["countedBytes"] = nil
        let old = try JSONDecoder().decode(ScanItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.countedBytes, 100, "an old cached scan counts the full size")
        XCTAssertEqual(ScanItem(url: URL(fileURLWithPath: "/m"), displayName: "m", tool: .ollama, category: .modelWeights,
                                sizeAllocated: 10, sizeLogical: 10, fileCount: 1, lastModified: nil, tier: .review,
                                explanation: "x", ruleID: "r", countedBytes: 99).countedBytes, 10)
    }

    func testCareHeadlineExcludesReportOnlyModelsButTheModuleBadgeKeepsThem() {
        func model(_ name: String, counted: Int64) -> ScanItem {
            ScanItem(url: URL(fileURLWithPath: "/h/.ollama/models/manifests/\(name)"), displayName: name, tool: .ollama,
                     category: .modelWeights, sizeAllocated: 100, sizeLogical: 100, fileCount: 1, lastModified: nil,
                     tier: .review, explanation: "x", ruleID: "models.ollama", cleanupMethod: CleanupMethod.none,
                     countedBytes: counted)
        }
        let cache = ScanItem(url: URL(fileURLWithPath: "/h/.cache/huggingface/transformers"), displayName: "t", tool: .huggingFace,
                             category: .modelWeights, sizeAllocated: 30, sizeLogical: 30, fileCount: 1, lastModified: nil,
                             tier: .review, explanation: "x", ruleID: "models.huggingface.legacy")
        var tally = CareTally()
        tally.begin(.rules, modules: [.modelsDocker])
        tally.add(model("a", counted: 100), physical: "/h/.ollama/models/manifests/a", stage: .rules)
        tally.add(model("b", counted: 20), physical: "/h/.ollama/models/manifests/b", stage: .rules)
        tally.add(cache, physical: "/h/.cache/huggingface/transformers", stage: .rules)
        XCTAssertEqual(tally.summaries[.modelsDocker]?.totalBytes, 150, "badge: shared blob once, plus the cleanable cache")
        XCTAssertEqual(tally.totals.totalBytes, 30, "headline: only what we can actually free")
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
        XCTAssertEqual(items.first { $0.displayName == "A/B" }?.sizeLogical, 4_000, "HF_HOME/hub is honoured, ~/.cache is not")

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
