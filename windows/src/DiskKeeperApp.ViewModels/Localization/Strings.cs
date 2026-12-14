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
        ["totals.summary"] = "{0} items · {1} reclaimable · Safe {2} · Review {3} · Keep {4}",
        ["warnings.title"] = "Warnings",
        ["warnings.count"] = "{0} warnings",
        ["flag.inUse"] = "In use",
        ["flag.sizeIncomplete"] = "Size is a lower bound",
        ["flag.symlink"] = "Symlink",
        ["flag.otherVolume"] = "Other volume not crossed",
        ["flag.needsFullDiskAccess"] = "Needs full disk access",
        ["flag.sharedStorage"] = "Shared with other models",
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
        ["tier.safe.long"] = "Caches, temporary files and old data the tool regenerates on its own. Cleaning it moves it to the Recycle Bin and costs you nothing except, sometimes, a slower first launch.",
        ["tier.review.long"] = "Things like old chat or session history you can no longer resume, a model you'd have to download again, or dependencies you'd have to reinstall. Read the explanation, then tick each item yourself. Review items are never selected in bulk.",
        ["tier.keep.long"] = "Recent, in use, or holding work that isn't saved anywhere else (for example uncommitted changes). AI Disk Keeper will not clean it.",
        ["category.aiToolData"] = "AI tool data",
        ["category.worktree"] = "Worktrees",
        ["codex.sessions.name"] = "Codex sessions · {0}",
        ["category.buildArtifact"] = "Build artifacts",
        ["category.modelWeights"] = "Model weights",
        ["category.systemJunk"] = "Temporary files",
        ["category.docker"] = "Docker",
        ["category.largeFile"] = "Large files",
        ["category.duplicate"] = "Duplicates",
        ["category.application"] = "Applications",
        ["category.appLeftover"] = "App leftovers",
        ["category.startupItem"] = "Startup items",

        // Selection + navigation
        ["select.allSafe"] = "Select all Safe",
        ["select.clear"] = "Clear",
        ["select.none"] = "Nothing selected.",
        ["select.summary"] = "{0} selected · {1} · Review {2}",
        ["tab.scan"] = "Scan",
        ["tab.history"] = "History",
        ["cleanup.clean"] = "Clean…",

        // Cleanup flow: preview
        ["cleanup.preview.title"] = "Review before cleaning",
        ["cleanup.preview.willTrash"] = "To the Recycle Bin ({0})",
        ["cleanup.preview.blocked"] = "Left alone ({0})",
        ["cleanup.preview.totals"] = "Frees up to {0} · {1} items",
        ["cleanup.planning"] = "Checking the selection…",
        ["cleanup.confirm"] = "Move to Recycle Bin",
        ["cleanup.cancel"] = "Cancel",
        ["cleanup.recheck"] = "Re-check",
        ["cleanup.stop"] = "Stop",
        ["cleanup.done"] = "Done",
        ["cleanup.notice.expired"] = "The previous plan expired, so it was re-checked. Confirm again to clean.",

        // Cleanup flow: executing + result
        ["cleanup.executing.title"] = "Cleaning…",
        ["cleanup.progress"] = "Cleaning {0} of {1}… {2}",
        ["cleanup.result.title"] = "Cleanup finished",
        ["cleanup.toast"] = "Moved to the Recycle Bin",
        ["cleanup.result.summary"] = "Moved {0} to the Recycle Bin · {1} · Skipped {2} · Failed {3}",
        ["cleanup.result.auditFailure"] = "The audit log stopped mid-run: {0}",
        ["cleanup.failed.title"] = "Cleanup could not run",
        ["cleanup.error.generic"] = "Cleanup failed: {0}",
        ["cleanup.error.audit"] = "Could not open the audit log, so nothing was cleaned: {0}",
        ["result.trashed"] = "Moved to the Recycle Bin",
        ["result.skipped"] = "Left alone",
        ["result.failed"] = "Failed",
        ["result.notAttempted"] = "Not attempted",

        // History
        ["history.title"] = "Cleanup history",
        ["history.empty"] = "No cleanup has run yet.",
        ["history.refresh"] = "Refresh",
        ["history.summary"] = "{0} entries · {1} moved to the Recycle Bin",

        // Blocker reasons (keyed by BlockerCode.CodeString)
        ["blocker.keepTier"] = "Marked Keep: this is never cleaned.",
        ["blocker.notActionable"] = "Report only: there is no cleanup action for this item.",
        ["blocker.methodNotSupported"] = "Cleanup method '{0}' is not supported yet.",
        ["blocker.toolCommandUnavailable"] = "Cleaning this with its own tool isn't available here.",
        ["blocker.notBulkSelectable"] = "Only Safe items can be selected in bulk. Tick this one on its own.",
        ["blocker.protectedPath"] = "Protected location, so it was left alone.",
        ["blocker.missing"] = "The item no longer exists.",
        ["blocker.isReparsePoint"] = "The item is now a link, junction or mount point.",
        ["blocker.symlinkInParentChain"] = "A parent folder is a link, so it was left alone.",
        ["blocker.identityChanged"] = "The item was replaced after it was scanned.",
        ["blocker.changedSinceScan"] = "The item changed after it was scanned. Rescan to review it again.",
        ["blocker.inUse"] = "In use by {0}.",
        ["blocker.inUseUnknown"] = "Could not tell whether something is using this, so it was left alone.",
        ["blocker.duplicate"] = "The item was selected more than once.",
        ["blocker.nestedInAnotherItem"] = "The item overlaps another selected item.",
        ["blocker.sizingFailed"] = "Could not re-measure the item, so it was left alone.",
        ["blocker.containsProtectedContent"] = "Contains protected files ({0}), so it was left alone.",
        ["blocker.trashFailed"] = "Could not move to the Recycle Bin: {0}",
        ["blocker.trashUnsupported"] = "The Recycle Bin is not available on this volume.",
        ["blocker.protectedContentScanIncomplete"] = "Could not finish checking this folder for protected files (more than {0} items), so it was left alone.",
        ["blocker.parentChanged"] = "The parent folder changed or could not be checked, so it was left alone.",
        ["blocker.unknown"] = "It was left alone for a safety reason this version does not describe.",
        ["cleanup.result.titleNone"] = "Nothing was cleaned",
        ["cleanup.result.noneHint"] = "Every selected item was left alone or could not be moved. Nothing was moved to the Recycle Bin.",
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
        ["totals.summary"] = "{0} mục · {1} có thể dọn · An toàn {2} · Cần xem {3} · Giữ lại {4}",
        ["warnings.title"] = "Cảnh báo",
        ["warnings.count"] = "{0} cảnh báo",
        ["flag.inUse"] = "Đang dùng",
        ["flag.sizeIncomplete"] = "Dung lượng là mức tối thiểu",
        ["flag.symlink"] = "Liên kết tượng trưng",
        ["flag.otherVolume"] = "Không sang ổ đĩa khác",
        ["flag.needsFullDiskAccess"] = "Cần quyền truy cập toàn đĩa",
        ["flag.sharedStorage"] = "Dùng chung với mô hình khác",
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
        ["codex.sessions.name"] = "Phiên Codex · {0}",
        ["category.buildArtifact"] = "Sản phẩm build",
        ["category.modelWeights"] = "Trọng số mô hình",
        ["category.systemJunk"] = "Tệp tạm",
        ["category.docker"] = "Docker",
        ["category.largeFile"] = "Tệp lớn",
        ["category.duplicate"] = "Tệp trùng",
        ["category.application"] = "Ứng dụng",
        ["category.appLeftover"] = "Tàn dư ứng dụng",
        ["category.startupItem"] = "Mục khởi động",

        // Selection + navigation
        ["select.allSafe"] = "Chọn tất cả An toàn",
        ["select.clear"] = "Bỏ chọn",
        ["select.none"] = "Chưa chọn mục nào.",
        ["select.summary"] = "Đã chọn {0} · {1} · Cần xem {2}",
        ["tab.scan"] = "Quét",
        ["tab.history"] = "Nhật ký",
        ["cleanup.clean"] = "Dọn…",

        // Cleanup flow: preview
        ["cleanup.preview.title"] = "Xem lại trước khi dọn",
        ["cleanup.preview.willTrash"] = "Vào Thùng rác ({0})",
        ["cleanup.preview.blocked"] = "Được giữ nguyên ({0})",
        ["cleanup.preview.totals"] = "Giải phóng tối đa {0} · {1} mục",
        ["cleanup.planning"] = "Đang kiểm tra lựa chọn…",
        ["cleanup.confirm"] = "Chuyển vào Thùng rác",
        ["cleanup.cancel"] = "Huỷ",
        ["cleanup.recheck"] = "Kiểm lại",
        ["cleanup.stop"] = "Dừng",
        ["cleanup.done"] = "Xong",
        ["cleanup.notice.expired"] = "Kế hoạch trước đã hết hạn nên được kiểm lại. Hãy xác nhận lại để dọn.",

        // Cleanup flow: executing + result
        ["cleanup.executing.title"] = "Đang dọn…",
        ["cleanup.progress"] = "Đang dọn {0}/{1}… {2}",
        ["cleanup.result.title"] = "Đã dọn xong",
        ["cleanup.toast"] = "Đã chuyển vào Thùng rác",
        ["cleanup.result.summary"] = "Đã chuyển {0} vào Thùng rác · {1} · Bỏ qua {2} · Lỗi {3}",
        ["cleanup.result.auditFailure"] = "Nhật ký bị dừng giữa chừng: {0}",
        ["cleanup.failed.title"] = "Không thể dọn",
        ["cleanup.error.generic"] = "Dọn thất bại: {0}",
        ["cleanup.error.audit"] = "Không mở được nhật ký nên không dọn gì: {0}",
        ["result.trashed"] = "Đã vào Thùng rác",
        ["result.skipped"] = "Được giữ nguyên",
        ["result.failed"] = "Lỗi",
        ["result.notAttempted"] = "Chưa thực hiện",

        // History
        ["history.title"] = "Nhật ký dọn dẹp",
        ["history.empty"] = "Chưa có lần dọn nào.",
        ["history.refresh"] = "Tải lại",
        ["history.summary"] = "{0} dòng · {1} đã vào Thùng rác",

        // Blocker reasons (keyed by BlockerCode.CodeString)
        ["blocker.keepTier"] = "Đánh dấu Giữ lại: không bao giờ dọn.",
        ["blocker.notActionable"] = "Chỉ báo cáo: không có hành động dọn cho mục này.",
        ["blocker.methodNotSupported"] = "Cách dọn '{0}' chưa được hỗ trợ.",
        ["blocker.toolCommandUnavailable"] = "Chưa thể dọn mục này bằng công cụ riêng của nó ở đây.",
        ["blocker.notBulkSelectable"] = "Chỉ mục An toàn mới chọn hàng loạt được. Hãy tự tick riêng mục này.",
        ["blocker.protectedPath"] = "Vị trí được bảo vệ nên được giữ nguyên.",
        ["blocker.missing"] = "Mục không còn tồn tại.",
        ["blocker.isReparsePoint"] = "Mục giờ là liên kết, junction hoặc điểm gắn kết.",
        ["blocker.symlinkInParentChain"] = "Một thư mục cha là liên kết nên được giữ nguyên.",
        ["blocker.identityChanged"] = "Mục đã bị thay thế sau khi quét.",
        ["blocker.changedSinceScan"] = "Mục đã thay đổi sau khi quét. Hãy quét lại để xem.",
        ["blocker.inUse"] = "Đang được {0} sử dụng.",
        ["blocker.inUseUnknown"] = "Không rõ có thứ gì đang dùng mục này nên được giữ nguyên.",
        ["blocker.duplicate"] = "Mục bị chọn nhiều lần.",
        ["blocker.nestedInAnotherItem"] = "Mục nằm chồng lên một mục khác đã chọn.",
        ["blocker.sizingFailed"] = "Không đo lại được mục nên được giữ nguyên.",
        ["blocker.containsProtectedContent"] = "Chứa tệp được bảo vệ ({0}) nên được giữ nguyên.",
        ["blocker.trashFailed"] = "Không chuyển vào Thùng rác được: {0}",
        ["blocker.trashUnsupported"] = "Thùng rác không khả dụng trên ổ đĩa này.",
        ["blocker.protectedContentScanIncomplete"] = "Không kiểm tra hết được thư mục này xem có tệp được bảo vệ không (hơn {0} mục) nên được giữ nguyên.",
        ["blocker.parentChanged"] = "Thư mục cha đã thay đổi hoặc không kiểm tra được nên được giữ nguyên.",
        ["blocker.unknown"] = "Mục được giữ nguyên vì một lý do an toàn mà phiên bản này không mô tả.",
        ["cleanup.result.titleNone"] = "Không có mục nào được dọn",
        ["cleanup.result.noneHint"] = "Mọi mục đã chọn đều được giữ nguyên hoặc không chuyển được. Không có mục nào được chuyển vào Thùng rác.",
    };
}
