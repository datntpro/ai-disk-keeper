namespace DiskKeeperApp.ViewModels.Localization;

/// <summary>
/// In-code localization table for the v4 read-only UI. Two languages, English and Vietnamese, matching the
/// macOS app's wording (the Swift <c>Localizable.xcstrings</c> tier copy is reproduced verbatim). Kept as a
/// plain dictionary rather than <c>.resw</c> so the presentation logic stays testable on any runtime and the
/// language can switch live without reloading resources.
/// </summary>
public sealed class Strings
{
    private readonly AppLanguage _language;
    private readonly IReadOnlyDictionary<string, string> _table;

    private Strings(AppLanguage language, IReadOnlyDictionary<string, string> table)
    {
        _language = language;
        _table = table;
    }

    public AppLanguage Language => _language;

    public static Strings For(AppLanguage language)
        => new(language, language == AppLanguage.Vietnamese ? Vietnamese : English);

    /// <summary>Returns the localized text for <paramref name="key"/>, or the key itself if missing.</summary>
    public string this[string key] => _table.TryGetValue(key, out var v) ? v : key;

    /// <summary>Localized text with <c>{0}</c>-style arguments substituted.</summary>
    public string Format(string key, params object[] args) => string.Format(this[key], args);

    private static readonly IReadOnlyDictionary<string, string> English = new Dictionary<string, string>
    {
        ["app.title"] = "AI Disk Keeper",
        ["scan.start"] = "Scan",
        ["scan.scanning"] = "Scanning…",
        ["scan.stop"] = "Stop",
        ["scan.idle"] = "Ready to scan.",
        ["scan.finished"] = "Scan finished.",
        ["scan.cancelled"] = "Scan stopped. Results are partial.",
        ["scan.readOnlyNote"] = "Read-only scan. Nothing is deleted or moved.",
        ["scan.progress"] = "{0} of {1} scanners · {2} items · {3}",
        ["sidebar.all"] = "All items",
        ["sidebar.tools"] = "By tool",
        ["sidebar.categories"] = "By category",
        ["list.empty"] = "No items yet. Run a scan to see what is using disk space.",
        ["list.emptyGroup"] = "No items in this group.",
        ["column.name"] = "Name",
        ["column.tier"] = "Tier",
        ["column.size"] = "Size",
        ["column.tool"] = "Tool",
        ["column.explanation"] = "Why",
        ["totals.summary"] = "{0} items · {1} · Safe {2} · Review {3} · Keep {4}",
        ["warnings.title"] = "Warnings",
        ["warnings.count"] = "{0} warnings",
        ["flag.inUse"] = "In use",
        ["flag.sizeIncomplete"] = "Size is a lower bound",
        ["flag.symlink"] = "Symlink",
        ["flag.otherVolume"] = "Other volume not crossed",
        ["flag.needsFullDiskAccess"] = "Needs full disk access",
        ["flag.sharedStorage"] = "Shared storage",
        ["flag.dataless"] = "Cloud-only",
        ["flag.containsProtectedContent"] = "Contains protected files",
        ["flag.suggestedKeeper"] = "Suggested keeper",
        ["lang.toggle"] = "Tiếng Việt",
        ["tier.safe.label"] = "Safe",
        ["tier.review.label"] = "Review",
        ["tier.keep.label"] = "Keep",
        ["tier.safe.short"] = "Safe to clean. It's rebuilt automatically or holds nothing you need.",
        ["tier.review.short"] = "Probably safe, but cleaning it costs something. Check it yourself.",
        ["tier.keep.short"] = "Shown so you know where space goes. Not cleanable.",
        ["tier.safe.long"] = "Caches, temporary files and old data the tool regenerates on its own. Cleaning it moves it to the Trash and costs you nothing except, sometimes, a slower first launch.",
        ["tier.review.long"] = "Things like old chat or session history you can no longer resume, a model you'd have to download again, or dependencies you'd have to reinstall. Read the explanation, then tick each item yourself. Review items are never selected in bulk.",
        ["tier.keep.long"] = "Recent, in use, or holding work that isn't saved anywhere else (for example uncommitted changes). AI Disk Keeper will not clean it.",
        ["category.aiToolData"] = "AI tool data",
        ["category.worktree"] = "Worktrees",
        ["category.buildArtifact"] = "Build artifacts",
        ["category.modelWeights"] = "Model weights",
        ["category.systemJunk"] = "System junk",
        ["category.docker"] = "Docker",
        ["category.largeFile"] = "Large files",
        ["category.duplicate"] = "Duplicates",
        ["category.application"] = "Applications",
        ["category.appLeftover"] = "App leftovers",
        ["category.startupItem"] = "Startup items",
    };

    private static readonly IReadOnlyDictionary<string, string> Vietnamese = new Dictionary<string, string>
    {
        ["app.title"] = "AI Disk Keeper",
        ["scan.start"] = "Quét",
        ["scan.scanning"] = "Đang quét…",
        ["scan.stop"] = "Dừng",
        ["scan.idle"] = "Sẵn sàng quét.",
        ["scan.finished"] = "Quét xong.",
        ["scan.cancelled"] = "Đã dừng quét. Kết quả chưa đầy đủ.",
        ["scan.readOnlyNote"] = "Quét chỉ đọc. Không xoá hay di chuyển gì cả.",
        ["scan.progress"] = "{0}/{1} bộ quét · {2} mục · {3}",
        ["sidebar.all"] = "Tất cả",
        ["sidebar.tools"] = "Theo công cụ",
        ["sidebar.categories"] = "Theo loại",
        ["list.empty"] = "Chưa có mục nào. Hãy quét để xem dung lượng đang bị chiếm.",
        ["list.emptyGroup"] = "Không có mục nào trong nhóm này.",
        ["column.name"] = "Tên",
        ["column.tier"] = "Bậc",
        ["column.size"] = "Dung lượng",
        ["column.tool"] = "Công cụ",
        ["column.explanation"] = "Vì sao",
        ["totals.summary"] = "{0} mục · {1} · An toàn {2} · Cần xem {3} · Giữ lại {4}",
        ["warnings.title"] = "Cảnh báo",
        ["warnings.count"] = "{0} cảnh báo",
        ["flag.inUse"] = "Đang dùng",
        ["flag.sizeIncomplete"] = "Dung lượng là mức tối thiểu",
        ["flag.symlink"] = "Liên kết tượng trưng",
        ["flag.otherVolume"] = "Không sang ổ đĩa khác",
        ["flag.needsFullDiskAccess"] = "Cần quyền truy cập toàn đĩa",
        ["flag.sharedStorage"] = "Lưu trữ dùng chung",
        ["flag.dataless"] = "Chỉ có trên mây",
        ["flag.containsProtectedContent"] = "Chứa tệp được bảo vệ",
        ["flag.suggestedKeeper"] = "Nên giữ lại",
        ["lang.toggle"] = "English",
        ["tier.safe.label"] = "An toàn",
        ["tier.review.label"] = "Cần xem",
        ["tier.keep.label"] = "Giữ lại",
        ["tier.safe.short"] = "Dọn thoải mái. Dữ liệu này được tạo lại tự động hoặc không chứa gì bạn cần.",
        ["tier.review.short"] = "Có thể dọn, nhưng bạn sẽ mất một thứ gì đó. Hãy tự kiểm tra trước.",
        ["tier.keep.short"] = "Chỉ hiển thị để bạn biết dung lượng đi đâu. Không thể dọn.",
        ["tier.safe.long"] = "Cache, tệp tạm và dữ liệu cũ mà công cụ tự tạo lại. Dọn đi chỉ là chuyển vào Thùng rác và bạn không mất gì, trừ việc đôi khi lần mở đầu tiên chậm hơn.",
        ["tier.review.long"] = "Gồm những thứ như lịch sử hội thoại hoặc phiên cũ mà bạn không thể tiếp tục được nữa, một mô hình bạn sẽ phải tải lại, hoặc các thư viện phụ thuộc bạn sẽ phải cài lại. Hãy đọc phần giải thích rồi tự chọn từng mục. Mục Cần xem không bao giờ được chọn hàng loạt.",
        ["tier.keep.long"] = "Mục gần đây, đang được dùng, hoặc chứa công việc chưa được lưu ở nơi nào khác (ví dụ các thay đổi chưa commit). AI Disk Keeper sẽ không dọn mục này.",
        ["category.aiToolData"] = "Dữ liệu công cụ AI",
        ["category.worktree"] = "Worktree",
        ["category.buildArtifact"] = "Sản phẩm build",
        ["category.modelWeights"] = "Trọng số mô hình",
        ["category.systemJunk"] = "Rác hệ thống",
        ["category.docker"] = "Docker",
        ["category.largeFile"] = "Tệp lớn",
        ["category.duplicate"] = "Tệp trùng",
        ["category.application"] = "Ứng dụng",
        ["category.appLeftover"] = "Tàn dư ứng dụng",
        ["category.startupItem"] = "Mục khởi động",
    };
}
