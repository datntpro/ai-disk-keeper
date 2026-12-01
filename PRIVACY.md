# Privacy Policy / Chính sách quyền riêng tư

Last updated / Cập nhật lần cuối: 2026-12-02

- [English](#english)
- [Tiếng Việt](#tiếng-việt)

---

## English

**AI Disk Keeper works offline and collects nothing about you.**

### What the app does with your data
- It scans folders on your Mac (read-only by default) to find disk usage left by AI coding tools.
  File names, paths and sizes are processed **on your Mac only**. They are never uploaded.
- Cleanup moves items to the Trash. The audit log, history, settings and cache are stored locally on your Mac.
- It has no account, no sign-in, no advertising and no third-party analytics.
- **No telemetry** and **no crash-reporting SDK** are included. Nothing is sent to the developer.

### Local tools the app runs
To understand your machine, the app may run these command-line tools that are already on your Mac, as you:
`git`, `gh`, `orca`, `docker`, `ollama`, `tmutil`. Their output is used on-device and is not sent anywhere by the app.

### The one network use: "Check PR status with GitHub CLI"
This setting is **off by default**. When you turn it on, the app runs `gh pr list`, and the GitHub CLI
contacts GitHub (using your own `gh` login) to read pull request state, so it can tell whether a worktree's
branch was merged. That traffic is between your `gh` and GitHub and is governed by
[GitHub's privacy statement](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement).
The developer does not receive it.

**To turn it off:** open the **Worktrees** screen and switch off *Check PR status with GitHub CLI*,
or switch it off in **Settings**. Without it, "merged" is judged from your local git history only.

### Permissions
If you grant **Full Disk Access**, the app can read protected folders to measure them. You can revoke it any time in
System Settings → Privacy & Security → Full Disk Access.

### Contact
Questions: open an issue at <https://github.com/datntpro/ai-disk-keeper/issues>.
We will update this file, and its date, if this policy changes.

---

## Tiếng Việt

**AI Disk Keeper hoạt động ngoại tuyến và không thu thập thông tin gì về bạn.**

### Ứng dụng xử lý dữ liệu của bạn thế nào
- Ứng dụng quét các thư mục trên máy Mac (mặc định chỉ đọc) để tìm dung lượng do công cụ AI lập trình để lại.
  Tên tệp, đường dẫn và kích thước chỉ được xử lý **trên máy của bạn**, không bao giờ được tải lên.
- Dọn dẹp chỉ chuyển mục vào Thùng rác. Nhật ký thao tác, lịch sử, cài đặt và bộ nhớ đệm được lưu cục bộ trên máy.
- Không có tài khoản, không đăng nhập, không quảng cáo, không dùng phân tích của bên thứ ba.
- **Không có telemetry** và **không có SDK báo lỗi**. Không có gì được gửi cho nhà phát triển.

### Công cụ cục bộ mà ứng dụng chạy
Để hiểu tình trạng máy, ứng dụng có thể chạy các công cụ dòng lệnh có sẵn trên máy bạn, với quyền của bạn:
`git`, `gh`, `orca`, `docker`, `ollama`, `tmutil`. Kết quả chỉ được dùng trên máy và ứng dụng không gửi đi đâu.

### Lần dùng mạng duy nhất: "Check PR status with GitHub CLI"
Cài đặt này **tắt theo mặc định**. Khi bật, ứng dụng chạy `gh pr list`, và GitHub CLI sẽ kết nối tới GitHub
(bằng tài khoản `gh` của chính bạn) để đọc trạng thái pull request, nhờ đó biết nhánh của worktree đã được merge chưa.
Lưu lượng này diễn ra giữa `gh` của bạn và GitHub, theo
[chính sách quyền riêng tư của GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement).
Nhà phát triển không nhận được dữ liệu này.

**Cách tắt:** mở màn hình **Worktrees** và tắt *Check PR status with GitHub CLI*,
hoặc tắt trong **Cài đặt**. Khi tắt, "đã merge" chỉ được xác định từ lịch sử git cục bộ.

### Quyền truy cập
Nếu cấp **Toàn quyền truy cập ổ đĩa**, ứng dụng đọc được các thư mục được bảo vệ để đo dung lượng. Bạn có thể thu hồi bất cứ lúc nào tại
Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Toàn quyền truy cập ổ đĩa.

### Liên hệ
Có câu hỏi, hãy mở issue tại <https://github.com/datntpro/ai-disk-keeper/issues>.
Nếu chính sách thay đổi, tệp này và ngày cập nhật sẽ được sửa.
