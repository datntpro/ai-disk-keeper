using DiskKeeperCore.Model;
using DiskKeeperCore.Safety;
using DiskKeeperCore.Scan;
using Xunit;

namespace DiskKeeperCore.Tests;

/// <summary>Model-weight listing from Ollama / Hugging Face / LM Studio: one Review item per model, read-only.</summary>
public class ModelWeightsScannerTests : IDisposable
{
    private readonly string _base;
    private readonly string _home;
    private readonly string _temp;

    public ModelWeightsScannerTests()
    {
        _base = Path.Combine(Path.GetTempPath(), "adk-model-" + Guid.NewGuid().ToString("N"));
        _home = Path.Combine(_base, "home");
        _temp = Path.Combine(_home, "AppData", "Local", "Temp");
        Directory.CreateDirectory(_temp);
    }

    public void Dispose()
    {
        try { Directory.Delete(_base, recursive: true); } catch { /* best effort */ }
    }

    [WindowsOnlyFact]
    public async Task Lists_each_model_as_one_review_item()
    {
        // Ollama: one manifest = one model; size summed from manifest layer sizes.
        var manifest = Path.Combine(_home, ".ollama", "models", "manifests", "registry.ollama.ai", "library", "llama3", "latest");
        Directory.CreateDirectory(Path.GetDirectoryName(manifest)!);
        File.WriteAllText(manifest,
            "{\"schemaVersion\":2,\"config\":{\"digest\":\"sha256:c\",\"size\":100}," +
            "\"layers\":[{\"digest\":\"sha256:a\",\"size\":2000},{\"digest\":\"sha256:b\",\"size\":3000}]}");

        // Hugging Face hub cache: models--<org>--<name>.
        ScanTestKit.WriteFile(Path.Combine(_home, ".cache", "huggingface", "hub", "models--bert-base--uncased", "snapshots", "x", "model.bin"), 6000);

        // LM Studio: <publisher>/<repo>/*.gguf.
        ScanTestKit.WriteFile(Path.Combine(_home, ".lmstudio", "models", "TheBloke", "Demo-GGUF", "demo.gguf"), 7000);

        var context = ScanTestKit.Context(_home, _temp);
        var sink = new CollectingSink();

        var before = ScanTestKit.Snapshot(_home, skipGit: false);
        await new ModelWeightsScanner().ScanAsync(context, sink, CancellationToken.None);
        var after = ScanTestKit.Snapshot(_home, skipGit: false);

        Assert.All(sink.Items, i => Assert.Equal(ItemCategory.ModelWeights, i.Category));
        Assert.All(sink.Items, i => Assert.Equal(RiskTier.Review, i.Tier));
        Assert.All(sink.Items, i => Assert.False(i.IsSelectable));          // Review + no cleanup path
        Assert.All(sink.Items, i => Assert.False(i.IsBulkSelectable));      // model weights never bulk

        var ollama = Assert.Single(sink.Items, i => i.Tool == ToolId.Ollama);
        Assert.Equal("llama3:latest", ollama.DisplayName);
        Assert.Equal(5100, ollama.SizeAllocated);

        var hf = Assert.Single(sink.Items, i => i.Tool == ToolId.HuggingFace);
        Assert.Equal("bert-base/uncased", hf.DisplayName);
        Assert.True(hf.SizeAllocated >= 6000);

        var lm = Assert.Single(sink.Items, i => i.Tool == ToolId.LmStudio);
        Assert.Equal("TheBloke/Demo-GGUF", lm.DisplayName);
        Assert.True(lm.SizeAllocated >= 7000);

        ScanTestKit.AssertUnchanged(before, after);
    }

    [WindowsOnlyFact]
    public async Task Honours_OLLAMA_MODELS_override()
    {
        var modelsDir = Path.Combine(_home, "custom-ollama");
        var manifest = Path.Combine(modelsDir, "manifests", "registry.ollama.ai", "library", "phi", "mini");
        Directory.CreateDirectory(Path.GetDirectoryName(manifest)!);
        File.WriteAllText(manifest, "{\"layers\":[{\"size\":1234}]}");

        var env = WindowsEnvironment.FromProfile(_home, _temp,
            new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["OLLAMA_MODELS"] = modelsDir });
        var sink = new CollectingSink();
        await new ModelWeightsScanner().ScanAsync(ScanTestKit.Context(env), sink, CancellationToken.None);

        var ollama = Assert.Single(sink.Items, i => i.Tool == ToolId.Ollama);
        Assert.Equal("phi:mini", ollama.DisplayName);
        Assert.Equal(1234, ollama.SizeAllocated);
    }
}
