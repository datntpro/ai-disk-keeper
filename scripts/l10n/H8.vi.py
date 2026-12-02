PREFIXES = ("logzip.",)

VI = {
    "logzip.action.label": "Thao tác",
    "logzip.action.trash": "Chuyển vào Thùng rác",
    "logzip.action.compress": "Nén",
    "logzip.action.compressOption": "Nén (giữ bản sao, nhỏ hơn khoảng 90%)",
    "logzip.review.title": "Nén %@?",
    "logzip.review.preview": "Nén %@ → còn khoảng %@; bản gốc sẽ bị xóa sau khi bản nén được kiểm tra.",
    "logzip.review.footer": "Bản gốc sẽ bị xóa sau khi bản nén được kiểm tra. Mọi thao tác đều được ghi vào nhật ký thao tác.",
    "logzip.review.confirm": "Nén %@",
    "logzip.trio.willCompress": "Sẽ nén",
    "logzip.trio.estimated": "Kích thước ước tính",
    "logzip.row.estimate": "→ khoảng %@",
    "logzip.progress.title": "Đang nén… %@ / %@",
    "logzip.result.openArchive": "Thư mục lưu trữ",
    "logzip.outcome.archived": "Đã lưu trữ",
    "logzip.outcome.archivedTo": "Đã lưu trữ tại %@",
    "logzip.result.summary": "đã lưu trữ · %@ · %@ · %@ bỏ qua",
    "logzip.history.restore": "Khôi phục",
    "logzip.history.archived": "Đã lưu trữ",
    "logzip.history.restored": "Đã khôi phục",
    "logzip.history.runRestored": "Đã khôi phục",
    "logzip.history.restoredTo": "Đã khôi phục về %@",
    "logzip.history.archiveMissing": "Tệp lưu trữ không còn trên đĩa",
    "logzip.history.alreadyRestored": "Đã được khôi phục",
    "logzip.history.restoreFailed": "Không thể khôi phục bản lưu trữ",
    "logzip.history.restoreExists": "Đã có tệp tại đường dẫn gốc nên không ghi đè.",
    "logzip.settings.section": "Lưu trữ nhật ký agent",
    "logzip.settings.reveal": "Hiển thị thư mục lưu trữ",
    "logzip.settings.note": "Nhật ký đã nén được kiểm tra trước khi xóa bản gốc. Bạn có thể khôi phục bất cứ lúc nào từ Lịch sử dọn dẹp.",
    "logzip.blocker.notCompressible": "Chỉ có thể nén nhật ký phiên agent AI cũ.",
    "logzip.blocker.dataless": "Tệp này chỉ nằm trên iCloud (dataless) nên không được nén.",
    "logzip.blocker.insufficientSpace": "Không đủ dung lượng trống để nén an toàn (cần bằng kích thước bản nén cộng thêm 1 GB).",
    "logzip.blocker.verifyFailed": "Bản nén không vượt qua kiểm tra; bản gốc được giữ nguyên.",
}

PLURALS = {
    "logzip.settings.minAge": {
        "en": {"one": "Only sessions older than %lld day", "other": "Only sessions older than %lld days"},
        "vi": {"other": "Chỉ nén phiên cũ hơn %lld ngày"},
    },
    "logzip.settings.keepNewest": {
        "en": {"one": "Keep the newest %lld session per project", "other": "Keep the newest %lld sessions per project"},
        "vi": {"other": "Giữ lại %lld phiên mới nhất mỗi dự án"},
    },
    "logzip.blocker.tooRecent": {
        "en": {"one": "Only sessions older than %lld day can be compressed.", "other": "Only sessions older than %lld days can be compressed."},
        "vi": {"other": "Chỉ có thể nén phiên cũ hơn %lld ngày."},
    },
    "logzip.blocker.keepNewest": {
        "en": {"one": "Keep the newest %lld session per project.", "other": "Keep the newest %lld sessions per project."},
        "vi": {"other": "Giữ lại %lld phiên mới nhất mỗi dự án."},
    },
}
