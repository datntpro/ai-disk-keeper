PREFIXES = ("wt.blocked.", "wt.ev.idleRel", "wt.ev.recentRel", "apps.explain.", "codex.sessionDay", "cleanup.result.nothingCleaned")
REMOVE = ("wt.ev.idle", "wt.ev.recent")

VI = {
    "wt.blocked.notMain": "Là bản checkout chính",
    "wt.blocked.workDone": "Còn việc chưa xong",
    "wt.blocked.clean": "Có thay đổi chưa commit",
    "wt.blocked.noPrecious": "Có tệp bí mật hoặc dữ liệu bị git bỏ qua",
    "wt.blocked.commitsSafe": "Có commit chưa được lưu ở nơi khác",
    "wt.blocked.noProcess": "Đang có tiến trình chạy ở đây",
    "wt.blocked.idle": "Mới được dùng gần đây",
    "wt.ev.idleRel": "Hoạt động gần nhất %@",
    "wt.ev.recentRel": "Hoạt động gần nhất %@",
    "codex.sessionDay": "Phiên Codex · %@",
    "cleanup.result.nothingCleaned": "Chưa dọn mục nào",
    "apps.explain.apple": "Thuộc macOS hoặc phần mềm của Apple. Chỉ hiển thị dung lượng; không thể gỡ ở đây.",
    "apps.explain.systemVolume": "Nằm trên ổ hệ thống được bảo vệ. Chỉ hiển thị dung lượng.",
    "apps.explain.symlink": "Liên kết tới ứng dụng lưu ở nơi khác. Chỉ hiển thị dung lượng.",
    "apps.explain.notTopLevel": "Nằm trong thư mục con của Applications (thư mục bộ ứng dụng hoặc nhà phát hành). Chỉ hiển thị dung lượng.",
    "apps.explain.notOwned": "Cài cho mọi người dùng (không thuộc về bạn). Hãy gỡ trong Finder; có thể cần mật khẩu quản trị viên.",
    "apps.explain.noBundleID": "Ứng dụng này không có bundle identifier. Chỉ hiển thị dung lượng.",
    "apps.explain.appStore": "Ứng dụng từ Mac App Store. Được chuyển vào Thùng rác; có thể xem cả các tệp còn sót lại.",
    "apps.explain.trash": "Được chuyển vào Thùng rác; có thể xem cả các tệp còn sót lại.",
}
