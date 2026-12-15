# Vietnamese strings for T66 (iOS backup labels and Xcode simulator runtimes). Apply with: scripts/l10n-regen.sh T66
PREFIXES = ("devtools.backup.", "devtools.runtime.")

VI = {
    "devtools.runtime.name": "Runtime simulator %@",
    "devtools.runtime.explain": "Runtime simulator cho %@. Gỡ bỏ sẽ giải phóng dung lượng bản tải về. Các simulator dùng runtime này sẽ không khởi động được cho đến khi bạn tải lại trong Xcode.",
    "devtools.runtime.explain.simulators": "Runtime simulator cho %@. Gỡ bỏ sẽ giải phóng dung lượng bản tải về. Số simulator đang dùng nó: %lld. Chúng sẽ không còn khả dụng sau khi runtime bị gỡ và không khởi động được cho đến khi bạn tải lại trong Xcode.",
    "devtools.runtime.inUse": "Một simulator dùng %@ đang chạy nên runtime này được giữ lại.",
    "devtools.backup.unknownDate": "một ngày không rõ",
    "devtools.backup.explain": "Bản sao lưu Finder của %@, tạo lần cuối vào %@. Xóa nó nghĩa là bạn không thể khôi phục thiết bị về bản sao lưu này. Nếu đây là bản sao lưu duy nhất, hãy giữ lại. Không bao giờ được xếp vào mức An toàn.",
    "devtools.backup.encrypted": "Bản sao lưu này được mã hóa nên cũng chứa mật khẩu đã lưu. Bạn cần mật khẩu của nó để khôi phục.",
}
