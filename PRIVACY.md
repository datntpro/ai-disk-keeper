# Privacy Policy / Chính sách quyền riêng tư

Last updated / Cập nhật lần cuối: 2026-12-20

- [English](#english)
- [Tiếng Việt](#tiếng-việt)
- [Windows (English)](#windows-english) · [Windows (Tiếng Việt)](#windows-tiếng-việt)

---

## English

**AI Disk Keeper works offline and collects nothing about you.** The only exception is the optional update check below, which sends no personal data. Optional crash reports stay on your Mac.

### What the app does with your data
- It scans folders on your Mac (read-only by default) to find disk usage left by AI coding tools.
  File names, paths and sizes are processed **on your Mac only**. They are never uploaded.
- The audit log (`audit.jsonl`), settings, history, cache and status files are stored locally on your Mac, in `~/Library/Application Support/AIDiskKeeper`.
- It has no account, no sign-in, no advertising and no third-party analytics.
- **No telemetry** and **no crash-reporting SDK** are included. Nothing about you is sent to the developer; the only request the app makes to the developer's server is the optional update check described below.

### What cleanup does
By default, cleanup **moves items to the Trash**, and always shows a preview first. Some actions are **not** a move to the Trash, and the app always asks before doing them:
- **Permanent delete**, only where you opt in (Settings). It cannot be undone from the Trash.
- **Compress / archive logs**, which writes an archive under `~/Library/Application Support/AIDiskKeeper/Archives` and removes the originals.
- **Tool commands**, such as `docker` (remove image, container or volume, prune build cache) and `xcrun simctl` (delete simulators). These are run by the tool itself and are not recoverable from the Trash.

### Local tools the app runs
To understand and clean your machine, the app may run these command-line tools that are already on your Mac, as you:
`git`, `gh`, `orca`, `docker` (talks only to your local Docker daemon), `xcrun simctl`, `xcode-select`, `hdiutil`, `launchctl` and `tmutil`.
While the menu bar popover is open, the app also runs `nettop` (part of macOS, no root needed) every few seconds to
read how many bytes each app has sent and received, so it can list the apps using the network. It does not see where the
traffic goes or what is in it. Those names and rates stay in memory only: they are not saved, logged or sent, and are
dropped when the popover closes. Switch off *Show apps using the network* in **Settings** and `nettop` is never run.
Their output is used on-device and is not sent anywhere by the app. The app only *reads* Ollama's model files; it does not run `ollama`.
Hints such as `pnpm`, `npm`, `go` or `tart` commands are shown as text you can copy; the app never runs them.
Storage ▸ Maintenance offers two fixed commands, **only when you press Run and confirm**: flushing the DNS cache
(`dscacheutil -flushcache` and `killall -HUP mDNSResponder`) and rebuilding the Spotlight index (`mdutil -E /`). They run through the
standard macOS administrator password prompt (`osascript`); the app never sees or stores the password, installs no helper and
runs nothing else as administrator. Each run is recorded in the local audit log. You can copy the same command and run it yourself instead.
Battery details (charge, capacity, cycle count, temperature) are read from the system's battery entry and stay on your Mac.

### Network use: "Check PR status with GitHub CLI"
This setting is **off by default**. When you turn it on, the app runs `gh pr list`, and the GitHub CLI
contacts GitHub (using your own `gh` login) to read pull request state, so it can tell whether a worktree's
branch was merged. That traffic is between your `gh` and GitHub and is governed by
[GitHub's privacy statement](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement).
The developer does not receive it.

**To turn it off:** open the **Worktrees** screen and switch off *Check PR status with GitHub CLI*,
or switch it off in **Settings**. Without it, "merged" is judged from your local git history only.

### Update check (macOS app)
The macOS app can check whether a newer version exists. On the **second launch** it asks whether to check automatically; you can
change the answer any time in **Settings › General › Updates**. **Check for Updates…** in the app menu always works, whatever you chose.
- **What is sent:** one HTTPS request for the update list (`appcast.xml`) at `https://updates.datnt.work/adk/appcast.xml`, once a day
  while automatic checks are on, or when you choose *Check for Updates…*. As with any web request, the server sees your IP address and the
  app name and version in the request. **No install ID, no account, no system profile and nothing about your files** is added.
- **How it is counted:** the update server only counts how many requests arrive (anonymous active-user count). It does not link a request to a person or a Mac.
- **Updates are never installed by themselves.** The app shows what is new and installs only after you press Install. Every update must be
  signed with the developer's key (EdDSA) and the app refuses it otherwise.
- **To turn it off:** switch off *Check for updates automatically* in **Settings**. Nothing is then requested until you choose *Check for Updates…*.
- Updates use [Sparkle](https://sparkle-project.org). The Homebrew cask and the Windows app update through their own channels.

### Crash and hang reports (macOS, optional)
The macOS app can keep reports about its own crashes and hangs, so you can see what went wrong and, if you wish, tell the developer. It uses Apple's
MetricKit (part of macOS, not a crash-reporting SDK of ours).
- **Off by default.** Switch it on in **Settings › General › Crash reports**. While it is off, nothing is stored and the app does not ask macOS for reports.
- **Stored only on your Mac,** in `~/Library/Application Support/AIDiskKeeper/Diagnostics` (folder readable only by you). Nothing is uploaded, no ID is created and
  there is no background request: the feature contains no network code.
- **What a report holds:** the kind (crash or hang), the date, the app and macOS versions, the Mac model, the reason and the call stack that macOS provides.
  Your user name, full name, computer name, home folder (`/Users/<name>`) and external drive names are removed **before** anything is saved.
  Only crashes and hangs are kept (no CPU or disk-write reports).
- **Limits:** at most 20 reports, 2 MB in total and 90 days; the oldest go first.
- **A short gap after you turn it on:** macOS groups reports into windows of about a day. Reports that began before you turned the feature on are never kept,
  so a crash in the first day after you switch it on may be skipped.
- **You send it, or nobody does.** In **Review reports…** you can read each report, **Copy** it, **Save to File…** or **Open GitHub Issue…**. The GitHub issue
  contains only a short summary (versions, reason, top frames) with every file path and drive name removed; you see the exact text and a warning first.
  **GitHub issues are public: anyone can read them.** The full report is never added to an issue unless you paste it yourself.
- **To stop:** switch the toggle off (you can delete the saved reports at that moment) or use **Delete All…** in the review window. Deleting removes the files from your Mac.

### Permissions
If you grant **Full Disk Access**, the app can read protected folders to measure them. You can revoke it any time in
System Settings › Privacy & Security › Full Disk Access.

### Contact
Questions: open an issue at <https://github.com/datntpro/ai-disk-keeper/issues>.
We will update this file, and its date, if this policy changes.

---

## Tiếng Việt

**AI Disk Keeper hoạt động ngoại tuyến và không thu thập thông tin gì về bạn.** Ngoại lệ duy nhất là việc kiểm tra cập nhật tùy chọn bên dưới, không gửi dữ liệu cá nhân nào. Báo cáo sự cố tùy chọn chỉ nằm trên máy Mac của bạn.

### Ứng dụng xử lý dữ liệu của bạn thế nào
- Ứng dụng quét các thư mục trên máy Mac (mặc định chỉ đọc) để tìm dung lượng do công cụ AI lập trình để lại.
  Tên tệp, đường dẫn và kích thước chỉ được xử lý **trên máy của bạn**, không bao giờ được tải lên.
- Nhật ký thao tác (`audit.jsonl`), cài đặt, lịch sử, cache và tệp trạng thái được lưu cục bộ trên máy, trong `~/Library/Application Support/AIDiskKeeper`.
- Không có tài khoản, không đăng nhập, không quảng cáo, không dùng phân tích của bên thứ ba.
- **Không có telemetry** và **không có SDK báo lỗi**. Không có thông tin nào về bạn được gửi cho nhà phát triển; yêu cầu duy nhất tới máy chủ của nhà phát triển là việc kiểm tra cập nhật tùy chọn được mô tả bên dưới.

### Dọn dẹp làm gì
Mặc định, dọn dẹp **chuyển mục vào Thùng rác** và luôn hiện bản xem trước. Một số thao tác **không** phải là chuyển vào Thùng rác, và ứng dụng luôn hỏi trước khi làm:
- **Xóa vĩnh viễn**, chỉ khi bạn bật trong Cài đặt. Không thể khôi phục từ Thùng rác.
- **Nén / lưu trữ nhật ký**, tạo tệp lưu trữ trong `~/Library/Application Support/AIDiskKeeper/Archives` rồi xóa bản gốc.
- **Lệnh của công cụ**, như `docker` (xóa image, container, volume, prune build cache) và `xcrun simctl` (xóa simulator). Chính công cụ đó thực hiện, không khôi phục được từ Thùng rác.

### Công cụ cục bộ mà ứng dụng chạy
Để hiểu và dọn dẹp máy, ứng dụng có thể chạy các công cụ dòng lệnh có sẵn trên máy bạn, với quyền của bạn:
`git`, `gh`, `orca`, `docker` (chỉ nói chuyện với Docker daemon trên máy), `xcrun simctl`, `xcode-select`, `hdiutil`, `launchctl` và `tmutil`.
Khi popover trên thanh menu đang mở, ứng dụng còn chạy `nettop` (có sẵn trong macOS, không cần quyền root) vài giây một lần
để đọc số byte mỗi ứng dụng đã gửi và nhận, rồi liệt kê các ứng dụng đang dùng mạng. Ứng dụng không biết dữ liệu đi tới đâu
hay chứa gì. Tên và tốc độ chỉ nằm trong bộ nhớ: không được lưu, ghi log hay gửi đi, và bị xóa khi popover đóng.
Tắt *Hiện ứng dụng dùng mạng* trong **Cài đặt** thì `nettop` không bao giờ được chạy.
Kết quả chỉ được dùng trên máy và ứng dụng không gửi đi đâu. Ứng dụng chỉ *đọc* tệp mô hình của Ollama, không chạy `ollama`.
Các gợi ý như lệnh `pnpm`, `npm`, `go` hay `tart` chỉ hiện dưới dạng văn bản để bạn sao chép; ứng dụng không bao giờ chạy chúng.
Mục Lưu trữ ▸ Bảo trì có hai lệnh cố định, **chỉ chạy khi bạn bấm Chạy và xác nhận**: xóa bộ nhớ đệm DNS
(`dscacheutil -flushcache` và `killall -HUP mDNSResponder`) và xây dựng lại chỉ mục Spotlight (`mdutil -E /`). Chúng chạy qua hộp thoại
mật khẩu quản trị viên chuẩn của macOS (`osascript`); ứng dụng không bao giờ thấy hay lưu mật khẩu, không cài trình hỗ trợ nào và
không chạy gì khác với quyền quản trị viên. Mỗi lần chạy được ghi vào nhật ký kiểm tra trên máy. Bạn cũng có thể sao chép lệnh và tự chạy.
Thông tin pin (mức sạc, dung lượng, số chu kỳ, nhiệt độ) được đọc từ mục pin của hệ thống và ở lại trên máy của bạn.

### Dùng mạng: "Check PR status with GitHub CLI"
Cài đặt này **tắt theo mặc định**. Khi bật, ứng dụng chạy `gh pr list`, và GitHub CLI sẽ kết nối tới GitHub
(bằng tài khoản `gh` của chính bạn) để đọc trạng thái pull request, nhờ đó biết nhánh của worktree đã được gộp chưa.
Lưu lượng này diễn ra giữa `gh` của bạn và GitHub, theo
[chính sách quyền riêng tư của GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement).
Nhà phát triển không nhận được dữ liệu này.

**Cách tắt:** mở màn hình **Worktrees** và tắt *Kiểm tra trạng thái PR bằng GitHub CLI*,
hoặc tắt trong **Cài đặt**. Khi tắt, "đã gộp" chỉ được xác định từ lịch sử git cục bộ.

### Kiểm tra cập nhật (ứng dụng macOS)
Ứng dụng macOS có thể kiểm tra xem có phiên bản mới không. Ở **lần mở thứ hai**, ứng dụng hỏi có tự động kiểm tra không; bạn có thể đổi lựa chọn
bất cứ lúc nào trong **Cài đặt › Chung › Cập nhật**. Mục **Kiểm tra cập nhật…** trong menu ứng dụng luôn dùng được, bất kể bạn chọn gì.
- **Thông tin được gửi:** một yêu cầu HTTPS lấy danh sách cập nhật (`appcast.xml`) tại `https://updates.datnt.work/adk/appcast.xml`, mỗi ngày một lần
  khi bật tự động kiểm tra, hoặc khi bạn chọn *Kiểm tra cập nhật…*. Như mọi yêu cầu web, máy chủ thấy địa chỉ IP của bạn cùng tên và phiên bản ứng dụng trong yêu cầu.
  **Không có mã định danh cài đặt, không tài khoản, không hồ sơ hệ thống và không có gì về tệp của bạn** được thêm vào.
- **Cách đếm:** máy chủ cập nhật chỉ đếm số yêu cầu nhận được (số người dùng hoạt động, ẩn danh). Máy chủ không gắn yêu cầu với một người hay một máy Mac.
- **Bản cập nhật không bao giờ tự cài.** Ứng dụng cho biết có gì mới và chỉ cài sau khi bạn bấm Cài đặt. Mọi bản cập nhật phải được ký bằng khóa (EdDSA)
  của nhà phát triển, nếu không ứng dụng từ chối.
- **Cách tắt:** tắt *Tự động kiểm tra cập nhật* trong **Cài đặt**. Khi đó không có yêu cầu nào được gửi cho đến khi bạn chọn *Kiểm tra cập nhật…*.
- Cập nhật dùng [Sparkle](https://sparkle-project.org). Homebrew cask và ứng dụng Windows cập nhật qua kênh riêng của chúng.

### Báo cáo sự cố (macOS, tùy chọn)
Ứng dụng macOS có thể lưu báo cáo về các lần chính nó thoát đột ngột hoặc bị treo, để bạn xem điều gì đã xảy ra và, nếu muốn, báo cho nhà phát triển. Tính năng dùng
MetricKit của Apple (một phần của macOS, không phải SDK báo cáo sự cố của chúng tôi).
- **Mặc định tắt.** Bật trong **Cài đặt › Chung › Báo cáo sự cố**. Khi tắt, không có gì được lưu và ứng dụng không hỏi macOS về báo cáo.
- **Chỉ lưu trên máy Mac của bạn,** tại `~/Library/Application Support/AIDiskKeeper/Diagnostics` (thư mục chỉ bạn đọc được). Không tải lên đâu cả, không tạo mã định danh
  và không có yêu cầu nền: tính năng này không chứa mã kết nối mạng.
- **Báo cáo gồm gì:** loại (thoát đột ngột hay treo), ngày, phiên bản ứng dụng và macOS, mẫu máy, lý do và call stack do macOS cung cấp.
  Tên người dùng, họ tên, tên máy, thư mục người dùng (`/Users/<tên>`) và tên ổ đĩa ngoài được bỏ đi **trước khi** lưu.
  Chỉ giữ báo cáo thoát đột ngột và treo (không giữ báo cáo CPU hay ghi đĩa).
- **Giới hạn:** tối đa 20 báo cáo, tổng 2 MB và 90 ngày; báo cáo cũ nhất bị xóa trước.
- **Một khoảng trống ngắn sau khi bạn bật:** macOS gom báo cáo theo cửa sổ khoảng một ngày. Báo cáo bắt đầu trước lúc bạn bật tính năng không bao giờ được giữ,
  nên sự cố trong ngày đầu sau khi bật có thể bị bỏ qua.
- **Bạn tự gửi, hoặc không ai gửi.** Trong **Xem báo cáo…**, bạn đọc từng báo cáo, rồi **Sao chép**, **Lưu ra tệp…** hoặc **Mở issue GitHub…**. Issue GitHub
  chỉ chứa bản tóm tắt ngắn (phiên bản, lý do, các frame đầu) đã bỏ mọi đường dẫn tệp và tên ổ đĩa; bạn thấy đúng nội dung và một cảnh báo trước.
  **Issue trên GitHub là công khai: ai cũng đọc được.** Báo cáo đầy đủ không bao giờ được thêm vào issue trừ khi bạn tự dán.
- **Để dừng:** tắt công tắc (lúc đó có thể xóa luôn các báo cáo đã lưu) hoặc dùng **Xóa tất cả…** trong cửa sổ xem báo cáo. Xóa nghĩa là tệp bị xoá khỏi máy Mac của bạn.

### Quyền truy cập
Nếu cấp **Toàn quyền truy cập ổ đĩa**, ứng dụng đọc được các thư mục được bảo vệ để đo dung lượng. Bạn có thể thu hồi bất cứ lúc nào tại
Cài đặt hệ thống › Quyền riêng tư & Bảo mật › Toàn quyền truy cập ổ đĩa.

### Liên hệ
Có câu hỏi, hãy mở issue tại <https://github.com/datntpro/ai-disk-keeper/issues>.
Nếu chính sách thay đổi, tệp này và ngày cập nhật sẽ được sửa.

---

## Windows (English)

This section covers **AI Disk Keeper for Windows** (Microsoft Store and zip release). The rest of this policy describes the macOS app.

**The Windows app works offline, collects nothing about you and has no telemetry.**

- **Local data only.** It scans folders in your user profile (read-only) to find disk usage left by AI coding tools. File names, paths and sizes are processed on your PC and never uploaded.
- **Where it stores things.** Cleanup history (the audit log) is kept in `%LOCALAPPDATA%\AIDiskKeeper`. Windows normally removes this folder when you uninstall the Store app; if you used the zip version before, you can delete the folder yourself.
- **Cleanup goes to the Recycle Bin.** Cleanup always shows a preview first and moves the items you confirm to the Recycle Bin. The app has no permanent-delete option.
- **Local tools.** It may run `git` and `docker`, read-only, if they are installed (optional). `docker` talks only to the Docker engine you have configured.
- **No network.** The Windows app makes no network connections of its own. It has no account, sign-in, advertising or third-party analytics, and nothing is sent to the developer.
- **Updates** come through the Microsoft Store (the zip version never checks for updates).
- **Permissions.** It runs as you, without administrator rights, and does not end other programs' processes.

Questions: <https://github.com/datntpro/ai-disk-keeper/issues>.

---

## Windows (Tiếng Việt)

Phần này áp dụng cho **AI Disk Keeper cho Windows** (Microsoft Store và bản zip). Các phần còn lại của chính sách mô tả ứng dụng macOS.

**Ứng dụng Windows hoạt động ngoại tuyến, không thu thập thông tin gì về bạn và không có telemetry.**

- **Chỉ dữ liệu cục bộ.** Ứng dụng quét các thư mục trong hồ sơ người dùng (chỉ đọc) để tìm dung lượng do công cụ lập trình AI để lại. Tên tệp, đường dẫn và kích thước chỉ được xử lý trên máy của bạn, không bao giờ được tải lên.
- **Nơi lưu dữ liệu.** Lịch sử dọn dẹp (nhật ký thao tác) nằm trong `%LOCALAPPDATA%\AIDiskKeeper`. Windows thường xóa thư mục này khi bạn gỡ ứng dụng Store; nếu trước đó bạn dùng bản zip, bạn có thể tự xóa thư mục.
- **Dọn dẹp chuyển vào Thùng rác.** Luôn hiện bản xem trước, rồi chuyển các mục bạn xác nhận vào Thùng rác. Ứng dụng không có tùy chọn xóa vĩnh viễn.
- **Công cụ cục bộ.** Ứng dụng có thể chạy `git` và `docker` ở chế độ chỉ đọc nếu đã cài (không bắt buộc). `docker` chỉ giao tiếp với Docker engine mà bạn đã cấu hình.
- **Không dùng mạng.** Ứng dụng Windows không tự kết nối mạng. Không tài khoản, không đăng nhập, không quảng cáo, không phân tích của bên thứ ba, và không có gì được gửi cho nhà phát triển.
- **Cập nhật** qua Microsoft Store (bản zip không bao giờ tự kiểm tra cập nhật).
- **Quyền.** Chạy với quyền của bạn, không cần quyền quản trị và không tắt tiến trình của chương trình khác.

Có câu hỏi: <https://github.com/datntpro/ai-disk-keeper/issues>.
