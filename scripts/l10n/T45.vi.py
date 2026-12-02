PREFIXES = ("cleanup.",)

VI = {
    "cleanup.review.titleBytes": "Chuyển %@ vào Thùng rác?",
    "cleanup.review.dryRun": "Đây là bản chạy thử: chưa có gì thay đổi. Mỗi mục được kiểm tra lại ngay trước khi chuyển.",
    "cleanup.trio.willMove": "Sẽ chuyển",
    "cleanup.trio.frees": "Giải phóng sau khi dọn sạch Thùng rác",
    "cleanup.trio.skipped": "Đã bỏ qua",
    "cleanup.row.thenPrune": "sau đó git worktree prune",
    "cleanup.row.tickedByYou": "do bạn chọn",
    "cleanup.row.keeping": "Giữ lại %@",
    "cleanup.row.moreReasons": "+%@ lý do khác",
    "cleanup.row.quitFirst": "%@ đang chạy — hãy thoát trước",
    "cleanup.planValid": "Kế hoạch còn hiệu lực %@",
    "cleanup.confirm": "Chuyển %@ vào Thùng rác",
    "cleanup.several": "Nhiều nguồn",
    "cleanup.result.complete": "Đã dọn dẹp xong",
    "cleanup.result.stopped": "Đã dừng dọn dẹp",
    "cleanup.result.problems": "Dọn dẹp xong nhưng có lỗi",
    "cleanup.result.summary": "đã chuyển vào Thùng rác · %@ · %@ · %@ bỏ qua",
    "cleanup.result.before": "Trước · trống %@",
    "cleanup.result.after": "Sau khi dọn sạch Thùng rác · trống %@",
    "cleanup.outcome.trashed": "Đã chuyển vào Thùng rác",
    "cleanup.outcome.pruned": "Đã vào Thùng rác · đã prune worktree",
    "cleanup.outcome.skipped": "Đã bỏ qua — %@",
    "cleanup.outcome.failed": "Không thành công — %@",
    "cleanup.next.rescan": "Quét lại",
    "cleanup.next.quit": "Thoát %@ rồi xem lại",
    "cleanup.next.openSettings": "Mở cài đặt",
    "cleanup.next.reveal": "Hiển thị trong Finder",
    "cleanup.next.protected": "Không cần làm gì — mục này được bảo vệ",
    "cleanup.next.tryLater": "Hãy thử lại sau. Không có gì khác bị thay đổi.",
    "cleanup.audit.paused": "Đã tạm dừng dọn dẹp: không dùng được nhật ký thao tác. Không chuyển thêm mục nào.",
    "cleanup.audit.revealFolder": "Hiển thị thư mục",
    "cleanup.a11y.row": "%@, %@, %@, %@",
}

# Plural keys (String Catalog `variations.plural`). Vietnamese has no plural forms, so only `other`.
PLURALS = {
    "cleanup.trio.items": {
        "en": {"one": "%lld item", "other": "%lld items"},
        "vi": {"other": "%lld mục"},
    },
    "cleanup.result.items": {
        "en": {"one": "%lld item", "other": "%lld items"},
        "vi": {"other": "%lld mục"},
    },
    "cleanup.result.errors": {
        "en": {"one": "%lld error", "other": "%lld errors"},
        "vi": {"other": "%lld lỗi"},
    },
    "cleanup.row.otherCopies": {
        "en": {"one": "+%lld other copy", "other": "+%lld other copies"},
        "vi": {"other": "+%lld bản sao khác"},
    },
}
