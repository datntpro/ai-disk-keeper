# Vietnamese strings for H4 (Worktree safe clean). Apply with: scripts/l10n-regen.sh H4
PREFIXES = ("wtclean.",)
REMOVE = ("wt.selectSafe.help",)

VI = {
    "wtclean.selectSafe.help": "Chọn tất cả worktree đã vượt qua cả bảy bước kiểm tra an toàn.",
    "wtclean.col.select": "Chọn",
    "wtclean.select.row": "Chọn %@",
    "wtclean.deselectAll": "Bỏ chọn",
    "wtclean.unsupportedPath": "Đường dẫn không hỗ trợ xóa tự động",
    "wtclean.sheet.notice": "Nhánh cục bộ luôn được giữ lại. Các tệp bị gitignore (như node_modules) sẽ bị xóa, không chuyển vào Thùng rác.",
    "wtclean.outcome.orca": "Đã gỡ bằng Orca",
    "wtclean.outcome.git": "Đã gỡ bằng git",
    "wtclean.blocker.notSafe": "Worktree không còn an toàn để dọn: %@",
    "wtclean.blocker.toolRefused": "%@ từ chối: %@",
}

PLURALS = {
    "wtclean.removeCount": {
        "en": {"one": "Remove %lld worktree…", "other": "Remove %lld worktrees…"},
        "vi": {"other": "Gỡ %lld worktree…"},
    },
}
