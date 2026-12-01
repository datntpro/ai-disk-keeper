# Thiết kế bản Windows của AI Disk Keeper

> **Trạng thái: BẢN NHÁP ĐỂ CHỦ DUYỆT (chưa code app).** Đây là bước 1 (phân tích + thiết kế)
> của mục tiêu "làm bản Windows". Tài liệu này kiểm kê bản macOS hiện tại, map từng cơ chế sang
> Windows, map lại mô hình an toàn, so sánh nền tảng và đề xuất một hướng, rồi phân rã mốc và rủi ro.
> Nguồn sự thật đã đọc: `docs/PLAN.md` (§5 kiến trúc, §6 rule JSON, §7 mô hình an toàn + 21 bất biến,
> §8 mốc), `README.md`, `docs/RELEASING.md` và các `docs/*.md` theo tính năng, cùng layout `Sources/`.
>
> **Chưa quyết gì cho tới khi chủ chốt.** Không có dòng nào ở đây là lệnh bắt đầu code.

---

## 0. Tóm tắt điều hành (đọc trước)

- Bản macOS là một **app SwiftUI + Swift Package**, lõi `DiskKeeperCore` không UI, đã làm xong M1–M4
  cộng loạt tính năng "H" (host monitor, worktree inventory, reclaimable, process control, log archive,
  SSD health). Toàn bộ sức mạnh nằm ở chỗ nó hiểu công cụ AI, worktree git, model, Docker và **an toàn
  khi xoá**.
- Gần như **không có code Swift nào chạy lại được trên Windows**. Mọi scanner, FS, git, safety guard,
  index, cleanup đều gọi thẳng syscall của macOS (libproc, FSEvents, APFS `getattrlist`, IOKit,
  `FileManager.trashItem`). Cái chia sẻ được chỉ là **mô hình miền + quyết định thiết kế + schema rule
  JSON + nội dung giải thích**, tức là tài liệu và dữ liệu, không phải code thực thi.
- **Đề xuất nền tảng: Phương án A — C#/.NET 8, lõi là class library + app UI WinUI 3**, dùng P/Invoke
  (qua `CsWin32`) cho Win32. Lý do: interop Win32 tốt nhất, hiệu năng gốc cho đọc MFT và băm trùng lặp,
  giao diện gốc, dễ ký Authenticode, dễ tuyển người. Dự phòng: **Avalonia** thay WinUI 3 nếu đóng gói
  MSIX/WinUI gây đau, hoặc nếu sau này muốn chạy cả Linux.
- **Điểm nguy hiểm nhất khi port là xoá an toàn**: Recycle Bin không giống Thùng rác macOS, gỡ app trên
  Windows rủi ro hơn nhiều (registry/MSI/dịch vụ), và OneDrive "Files On-Demand" (placeholder reparse
  point) dễ bị vô tình tải cả terabyte về nếu quét sai.

---

## 1. Kiểm kê tính năng bản macOS

### 1.1 Kiến trúc (PLAN §5)

```
AIDiskKeeper (app SwiftUI)  ──▶  AIDiskKeeperUI (các module màn hình)
         │
         ▼
DiskKeeperCore (library, KHÔNG UI)
  Model · FS · Rules · Scan · Scanners · Git · Safety · Cleanup ·
  Persistence · Index · Map · Volume · Process · SystemMonitor · ToolCommand · HostStatus
  + Resources/Rules/*.json (rule dạng dữ liệu)
CNVMeSMART (shim C đọc NVMe SMART qua IOKit)
adk, adk-scan (2 CLI)
```

Nguyên tắc nền: quét **chỉ đọc**, mọi thay đổi FS chỉ qua `CleanupEngine`, concurrency Swift 6
(actor + `TaskGroup` + `AsyncStream`), không phụ thuộc bên thứ ba trong v1.

### 1.2 Scanner (nguồn sinh `ScanItem`)

| Scanner | id | Việc | Cơ chế macOS cốt lõi |
|---|---|---|---|
| RuleScanner | (theo rule) | Chạy mọi rule JSON (công cụ AI, system junk, dev-caches) | Template đường dẫn `~ $HOME $TMPDIR $APP_SUPPORT $CACHES $LOGS`, `FileManager` |
| WorktreeScanner | — | Tìm & phân loại worktree git theo trạng thái | `git worktree list --porcelain`, `GIT_OPTIONAL_LOCKS=0`, libproc (cwd) |
| ArtifactScanner | — | `node_modules`, `.venv`, `target`, `.next`, `dist`, `DerivedData`… | Đi cây FS |
| ModelScanner (Ollama/HF/LMStudio) | — | Model weights, duyệt theo từng model | Đọc manifest Ollama/HF, `getattrlist` cho clone |
| DockerScanner | `docker` | Image/container/volume/build cache "ảo" | `docker` CLI qua unix socket `~/.docker/run/docker.sock` |
| LargeFileScanner | `large-files` | File lớn + lâu không mở, luôn Review | Đọc `DiskTree`, Spotlight last-used, atime/mtime |
| DuplicateScanner | `duplicates` | File trùng byte, tách clone/hardlink | Băm SHA-256 từng phần/toàn phần, `getattrlist` APFS |
| AppInventoryScanner | — | Liệt kê app đã cài | LaunchServices, chữ ký, Spotlight |
| AppLeftoverScanner | `app-leftovers` | Rác còn lại của app trong `~/Library` | Khớp bundle id / tên dev |
| StartupItemScanner | — | LaunchAgent/LaunchDaemon | Đọc `*.plist`, `launchctl print` (chỉ đọc) |
| Simulator scanner | — | Simulator Xcode không còn runtime | `xcrun simctl list` |
| Build-cache scanner | — | DerivedData, pnpm store, Tart OCI/VM | Đi cây FS, đọc `info.plist` |

### 1.3 Tính năng theo chủ đề

- **Mô hình an toàn**: tier Safe/Review/Keep, protected-paths denylist cứng, phát hiện đang dùng, dry-run,
  re-validate lúc chạy, Thùng rác mặc định, audit log, không quyền cao, không mạng.
- **Git-state-aware** cho worktree: 7 kiểm tra, chỉ Safe khi đã merge + sạch + không stash + không commit
  chưa đẩy + không process đang chạy trong đó + đủ cũ.
- **Reclaimable thật (H6)**: `getattrlist` APFS `ATTR_CMNEXT_*` để trừ phần clone/hardlink dùng chung.
- **Host monitor (H1)**: I/O đĩa theo agent/worktree, xu hướng dung lượng trống, qua IOKit
  `IOBlockStorageDriver` + libproc `proc_pid_rusage`.
- **System monitor (T50)**: CPU/RAM/mạng trên menu bar, `host_statistics`, `sysctl`, `getifaddrs`.
- **SSD health (H9)**: NVMe SMART qua IOKit (shim C `CNVMeSMART`).
- **Process control (H5)**: chỉ `SIGSTOP`/`SIGCONT` + `setpriority(PRIO_DARWIN_BG)`, có auto-resume.
- **Disk index/map (T29/T30)**: một lần đi cây FS (fts) ra `DiskTree`, layout icicle + treemap.
- **Host status (`status.json` + CLI `adk`)**: app ghi JSON mỗi 30s cho agent đọc; `adk status` trả exit code.
- **Log archive (H8)**: nén transcript cũ (verify SHA-256 rồi mới `unlink`).
- **Bản địa hoá (T49)**: mọi chuỗi vi + en qua String Catalog.

### 1.4 Màn hình UI (`Sources/AIDiskKeeperUI/Modules/…`)

AIWorkspace, Activity (Disk Activity + Process control), Apps (Uninstaller), CareScan, DiskMap, Duplicates,
LargeOld, Overview (Care hero), Startup, Storage (SSD + snapshot), cùng Scan shell, Cleanup sheet,
Onboarding (Full Disk Access), Settings, Schedule, MenuBar, SystemMonitor, HostStatus.

### 1.5 CLI

| CLI | Việc |
|---|---|
| `adk status [--json] [--worktree P] [--max-age S] [--quiet]` | Đọc `status.json`, trả exit code 0/10/20/3/2/4 cho hook của agent |
| `adk-scan [--rules-dir DIR] [--tool ID] [--json] [--cache]` | Chỉ-dev, chạy rule JSON trên home thật và in ra, để đo |

---

## 2. Bảng map cơ chế macOS → Windows

Mỗi dòng: **cơ chế Mac → tương đương Windows → độ khó/rủi ro → ghi chú**. Độ khó: 🟢 dễ (API 1-1),
🟡 vừa (có API nhưng khác ngữ nghĩa), 🔴 khó (phải thiết kế lại hoặc không có tương đương sạch).

### 2.1 Xoá, Thùng rác, hệ thống tập tin

| Cơ chế Mac | Tương đương Windows | Khó/rủi ro | Ghi chú |
|---|---|---|---|
| Thùng rác `FileManager.trashItem` | `IFileOperation` (COM, ưu tiên) với cờ `FOFX_RECYCLEONDELETE`; dự phòng `SHFileOperation` + `FOF_ALLOWUNDO` | 🟡 rủi ro cao | Recycle Bin là **theo từng volume** (`\$Recycle.Bin\<SID>`); ổ mạng/USB/volume không bật thường **xoá thẳng không undo** → phải kiểm tra trước và chặn, không được coi như luôn khôi phục được |
| FSEvents (theo dõi thay đổi FS) | **USN Change Journal** (`FSCTL_QUERY_USN_JOURNAL`/`READ_USN_JOURNAL`) cho quét tăng dần; `ReadDirectoryChangesW` cho theo dõi thời gian thực | 🟡 | USN cần quyền đọc volume (thường cần quản trị cho ổ hệ thống). Phần lớn bản Mac **không dùng FSEvents để quét**, chỉ dùng cache incremental; Windows có thể dùng USN để làm cache đó nhanh hơn |
| Kích thước cấp phát `st_blocks × 512` | `GetCompressedFileSize` (kích thước trên đĩa) + `GetFileInformationByHandleEx`/`FSCTL_GET_RETRIEVAL_POINTERS` cho sparse | 🟡 | NTFS nén/sparse khác APFS; "size on disk" là con số tương ứng |
| APFS clone / `getattrlist` privatesize | **Không có tương đương 1-1.** NTFS không có copy-on-write per-file; ReFS có block clone (`FSCTL_DUPLICATE_EXTENTS_TO_FILE`); dedup là tính năng server (Data Dedup) | 🔴 | Phải **thiết kế lại "reclaimable"** cho Windows: hardlink (`FindFirstFileNameW`, link count từ `GetFileInformationByHandle`), sparse, và nếu ReFS thì block clone. Trên NTFS thường coi mỗi bản là chiếm đủ |
| Dataless `SF_DATALESS` (iCloud) + chính sách không materialize | **Reparse point placeholder** của Cloud Files API (OneDrive Files On-Demand, `IO_REPARSE_TAG_CLOUD*`); kiểm tra `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`/`RECALL_ON_OPEN` | 🔴 rủi ro cao | **Nguy hiểm**: mở/đọc/băm một placeholder sẽ kéo file từ cloud về (tốn băng thông + đầy đĩa). Phải phát hiện qua thuộc tính và **không bao giờ đọc nội dung**; dùng `CfGetPlaceholderInfo` nếu cần. Đây là bất biến 14 bản Windows |
| Hardlink dedupe khi tính size | `FindFirstFileNameW`/`FindNextFileNameW` + `nNumberOfLinks` | 🟢 | Ngữ nghĩa gần như giống |
| `realpath`/`lstat`, không theo symlink | `GetFinalPathNameByHandle` (mở handle chỉ-truy-vấn với `FILE_FLAG_BACKUP_SEMANTICS`, **theo** reparse point tới target thật rồi lấy đường dẫn chuẩn) | 🟡 | Windows có symlink, junction, mount point (reparse points). Resolver **đi theo** link tới target rồi để guard so target với bảng protected — KHÔNG dùng `FILE_FLAG_OPEN_REPARSE_POINT` (cờ đó mở chính link mà không theo). Nhờ vậy symlink/junction trỏ vào vùng protected bị chặn qua đường đã resolve, giống macOS chặn symlink |
| Disk index (fts đi cây 1 lần) | Đọc **MFT** trực tiếp (`FSCTL_ENUM_USN_DATA` hoặc parse `$MFT`) để liệt kê nhanh; dự phòng đi cây bằng `FindFirstFileEx` (`FindExInfoBasic`, `FIND_FIRST_EX_LARGE_FETCH`) | 🟡 | Đọc MFT nhanh hơn nhiều (như WizTree) nhưng cần quyền quản trị cho ổ; đi cây thường thì chậm hơn nhưng không cần quyền. Nên hỗ trợ cả hai |

### 2.2 Đường dẫn dữ liệu công cụ AI trên Windows

| Công cụ | Mac | Windows (dự kiến, cần xác minh trên máy thật) |
|---|---|---|
| Claude Code (CLI) | `~/.claude`, `~/.claude.json` | `%USERPROFILE%\.claude`, `%USERPROFILE%\.claude.json` |
| Claude desktop | `~/Library/Application Support/Claude` | `%APPDATA%\Claude` (dữ liệu) + `%LOCALAPPDATA%\Claude` (cache/Code Cache) |
| Cursor | `~/.cursor`, `$APP_SUPPORT/Cursor` | `%USERPROFILE%\.cursor`, `%APPDATA%\Cursor`, `%LOCALAPPDATA%\Cursor` |
| Codex | `~/.codex` | `%USERPROFILE%\.codex` |
| Gemini / Antigravity | `~/.gemini` | `%USERPROFILE%\.gemini` |
| Kiro | `~/.kiro` | `%USERPROFILE%\.kiro` |
| Windsurf | `~/.windsurf`, `$APP_SUPPORT/Windsurf` | `%USERPROFILE%\.windsurf`, `%APPDATA%\Windsurf`, `%LOCALAPPDATA%\Windsurf` |
| Copilot | `~/.config/github-copilot` | `%LOCALAPPDATA%\github-copilot` (và cache của IDE) |
| Aider | `~/.aider*` | `%USERPROFILE%\.aider*` |
| Continue | `~/.continue` | `%USERPROFILE%\.continue` |
| Orca | `~/orca/workspaces` | `%USERPROFILE%\orca\workspaces` (nếu Orca có bản Windows; cần xác minh) |

Độ khó 🟡: cùng cấu trúc nhưng Windows **tách Roaming (`%APPDATA%`) và Local (`%LOCALAPPDATA%`)**; cache
đi Local, cấu hình đi Roaming. Rule JSON phải có **tập template đường dẫn Windows mới** (`%USERPROFILE%`,
`%APPDATA%`, `%LOCALAPPDATA%`, `%PROGRAMDATA%`, `%TEMP%`) và một loader đọc chúng.

### 2.3 Model weights & Docker

| Mục | Mac | Windows | Khó |
|---|---|---|---|
| Ollama | `~/.ollama/models` | `%USERPROFILE%\.ollama\models`, hoặc `OLLAMA_MODELS` | 🟢 |
| Hugging Face | `~/.cache/huggingface` | `%USERPROFILE%\.cache\huggingface`, hoặc `HF_HOME`/`HF_HUB_CACHE` | 🟢 |
| LM Studio | `~/.cache/lm-studio`, `~/.lmstudio` | `%USERPROFILE%\.lmstudio\models` (cần xác minh) | 🟡 |
| Docker Desktop | VM image `Docker.raw` trong `~/Library/Containers/...`; CLI qua unix socket | Backend **WSL2**: `%LOCALAPPDATA%\Docker\wsl\*.vhdx` (ví dụ `disk\docker_data.vhdx`); CLI qua **named pipe** `\\.\pipe\docker_engine` | 🟡 | `docker` CLI gần như y hệt; chỉ đổi cách phát hiện runtime & socket. OrbStack/Colima **không có trên Windows**, bỏ |
| VHDX không thu nhỏ khi xoá object | Giống Mac (disk image không tự co) | Thêm: WSL2 có thể co bằng `Optimize-VHD`/`wsl --shutdown` + `diskpart compact` | 🟡 | Chỉ hiển thị kích thước; **không tự nén/xoá** (giống bất biến Docker của Mac) |

### 2.4 Worktree git, build artifact

| Mục | Mac | Windows | Khó |
|---|---|---|---|
| git worktree | `git worktree list --porcelain`, `GIT_OPTIONAL_LOCKS=0` | **y hệt** (git đa nền tảng, Git for Windows) | 🟢 | Chỉ đổi cách tìm `git.exe` (không dùng `PATH` bừa; dò `C:\Program Files\Git\cmd\git.exe`) và xử lý đường dẫn `\` |
| Process có cwd trong worktree | libproc `PROC_PIDVNODEPATHINFO` | `GetProcessImageFileName` + **không có API cwd trực tiếp**; dùng NtQueryInformationProcess (PEB) hoặc handle enumeration (`NtQuerySystemInformation`) | 🔴 | Lấy cwd tiến trình trên Windows khó và cần quyền; có thể thay bằng "có handle mở trong thư mục" qua Restart Manager |
| Build artifact (`node_modules`…) | Đi cây FS | Đi cây FS, như nhau | 🟢 | |

### 2.5 Protected paths (thông tin nhạy cảm)

| Mac | Windows | Khó |
|---|---|---|
| `~/.ssh`, `~/.aws`, `~/.gnupg`, `~/.kube`, `~/.docker/config.json` | `%USERPROFILE%\.ssh`, `.aws`, `.gnupg`, `.kube`, `.docker\config.json` (cùng tên) | 🟢 |
| Keychain | **DPAPI** (không phải file để xoá) + **Credential Manager** (`%LOCALAPPDATA%\Microsoft\Credentials`, `%APPDATA%\Microsoft\Credentials`, `Microsoft\Vault`) + `Microsoft\Protect` (khoá DPAPI) | 🔴 | Phải **thêm vào denylist cứng** các thư mục Credentials/Vault/Protect; xoá nhầm làm mất mật khẩu đã lưu |
| `.env`, `*.pem`, `id_rsa*`, `*.p12` (basename) | Giống hệt (quy tắc theo tên, đa nền tảng) | 🟢 |
| `~/Library/Preferences`, Mail, Messages | `%APPDATA%\Microsoft\*` (Outlook `.ost/.pst`, Sticky Notes…), hồ sơ trình duyệt | 🟡 | Danh sách khác, nguyên tắc như nhau |
| `.zsh_history`, shell config | `%USERPROFILE%\.bash_history` (Git Bash), PowerShell `ConsoleHost_history.txt`, profile `.ps1` | 🟡 | |
| "ngoài `~` và `$TMPDIR` là cấm" | "ngoài `%USERPROFILE%` và `%TEMP%` là cấm" + chặn `C:\Windows`, `C:\Program Files*`, `C:\ProgramData`, gốc ổ | 🟡 | Khái niệm "root cho phép" giữ nguyên, danh sách system-root khác |

### 2.6 Gỡ app & rác còn lại

| Mac | Windows | Khó/rủi ro |
|---|---|---|
| App là `.app` bundle, gỡ = chuyển bundle vào Thùng rác (bất biến 15) | **Không có bundle.** App cài qua: (1) **registry Uninstall keys** `HKLM/HKCU\...\Uninstall\*` (`UninstallString`/`QuietUninstallString`), (2) **MSI** (`msiexec /x`), (3) **Store/MSIX** (`Get-AppxPackage`/`Remove-AppxPackage`), (4) app "portable" chỉ là thư mục | 🔴 rủi ro cao hơn Mac nhiều |
| Trashing bundle có thể undo | Chạy uninstaller **không undo được**, có thể chạy script tuỳ ý, cần quyền cao | 🔴 | Thiết kế: **không tự chạy uninstaller trong v1**; chỉ liệt kê + "mở Apps & Features" hoặc hiển thị lệnh để người dùng tự chạy. Rác còn lại (thư mục trong `%APPDATA%`/`%LOCALAPPDATA%` theo publisher/tên) mới được chuyển Recycle Bin |
| Leftover trong `~/Library` theo bundle id | Leftover trong `%APPDATA%`/`%LOCALAPPDATA%`/`%PROGRAMDATA%` theo **tên publisher + tên app** (không có bundle id chuẩn); registry orphan keys | 🟡 | Khớp kém chắc hơn bundle id → mặc định Review, không bao giờ pre-tick |

### 2.7 Startup items

| Mac | Windows | Khó/rủi ro |
|---|---|---|
| launchd: `~/Library/LaunchAgents` (user), `/Library/LaunchAgents`, `/Library/LaunchDaemons`; chỉ hành động = chuyển plist agent **hỏng** của user vào Thùng rác | **Nhiều nguồn hơn**: (1) Run/RunOnce keys `HKCU`/`HKLM` (+ `Wow6432Node`), (2) **Startup folder** `shell:startup`, `shell:common startup`, (3) **Task Scheduler** (`\Microsoft\...` và task người dùng), (4) **Windows Services** | 🔴 | Rủi ro cao: tắt dịch vụ/task hệ thống làm hỏng máy. Thiết kế: **chỉ-đọc + liệt kê**; hành động an toàn duy nhất giống Mac là xoá mục **trỏ tới file không còn tồn tại** trong Startup folder/Run key của **user** (không đụng HKLM, Services, Task hệ thống) |

### 2.8 Giám sát phần cứng

| Mac | Windows | Khó |
|---|---|---|
| NVMe SMART qua IOKit (shim C `CNVMeSMART`) | `DeviceIoControl` với `IOCTL_STORAGE_QUERY_PROPERTY` (`StorageDeviceProtocolSpecificProperty`, NVMe health log 0x02) hoặc `IOCTL_STORAGE_PREDICT_FAILURE`; dự phòng `smartctl` (smartmontools) | 🔴 | API khác hẳn, cần parse log page NVMe/ATA SMART; mở `\\.\PhysicalDriveN` cần **quyền quản trị**. Giữ nguyên: chỉ đọc, không serial, hiện wear/spare/nhiệt độ |
| I/O đĩa per-process (IOKit + `proc_pid_rusage`) | Performance Counters (`GetProcessIoCounters`), ETW (kernel disk I/O), hoặc PDH | 🟡 | Có đủ API nhưng mô hình khác; attribute theo agent/worktree phải làm lại |
| CPU/RAM/mạng (`host_statistics`, `getifaddrs`) | `GetSystemTimes`, `GlobalMemoryStatusEx`, `GetIfTable2`, PDH | 🟢 | |
| Dung lượng trống volume Data | `GetDiskFreeSpaceEx` trên ổ người dùng (thường `C:`) | 🟢 | |

### 2.9 Process control

| Mac | Windows | Khó/rủi ro |
|---|---|---|
| Pause = `SIGSTOP`, resume = `SIGCONT`; chạy nền = `setpriority(PRIO_DARWIN_BG)` | Pause/resume **toàn tiến trình**: `NtSuspendProcess`/`NtResumeProcess` (ntdll, không chính thức) hoặc suspend từng thread `SuspendThread`/`ResumeThread`; giới hạn tài nguyên = **Job Objects** (`SetInformationJobObject`, CPU rate, I/O priority), hạ ưu tiên = `SetPriorityClass(IDLE_PRIORITY_CLASS)` | 🔴 | `NtSuspendProcess` không có API công khai → rủi ro treo tiến trình giữa chừng, deadlock nếu nó giữ lock dùng chung. Giữ nguyên nguyên tắc Mac: chỉ tiến trình cùng user, không đụng pid hệ thống/UI shell, luôn có auto-resume, re-verify danh tính trước mỗi lần. Ưu tiên **Job Object + hạ ưu tiên** (an toàn hơn), suspend để sau |

### 2.10 Ký & phân phối

| Mac | Windows | Khó |
|---|---|---|
| Developer ID signing + notarize + staple + hardened runtime + Gatekeeper | **Authenticode** (`signtool sign /fd sha256 /tr <RFC3161 timestamp>`), chứng chỉ **OV hoặc EV Code Signing**; **không có dịch vụ notarize** — thay bằng **SmartScreen reputation** (tích luỹ theo thời gian; **EV cert** được tin ngay) | 🟡 | CI đổi từ `codesign`/`notarytool` sang `signtool`; đóng gói MSIX (ký) hoặc MSI/EXE (Inno/WiX, ký). Phần ký **chờ mua chứng chỉ**, tương tự Mac chờ tài khoản Apple Developer |

### 2.11 Thư viện media được bảo vệ

| Mac | Windows | Khó |
|---|---|---|
| `*.photoslibrary`, `*.musiclibrary`… (basename, package) | Windows không có "library package"; thay bằng **known folders** `FOLDERID_Pictures`, `Music`, `Videos` và kho của app Photos (`%LOCALAPPDATA%\Packages\Microsoft.Windows.Photos_*`) | 🟡 | Bảo vệ theo known-folder + thư mục app Photos/Groove; nguyên tắc "không hash, không đi vào bằng scanner trùng lặp/file lớn" giữ nguyên |

---

## 3. Mô hình an toàn: map 21 bất biến §7 sang Windows

Ký hiệu: ✅ dịch gần như trực tiếp · ⚠️ dịch được nhưng đổi cơ chế/ngữ nghĩa · 🆕 **cần thiết kế mới cho Windows**.

| # | Bất biến (Mac) | Trạng thái | Cách làm trên Windows |
|---|---|---|---|
| 1 | Quét chỉ đọc; git `GIT_OPTIONAL_LOCKS=0`, không fetch | ✅ | Mở file read-only, git giữ y nguyên |
| 2 | Tier Safe/Review/Keep; dữ liệu cá nhân không bao giờ Safe; model luôn Review | ✅ | Thuần miền, không phụ thuộc OS |
| 3 | Protected-paths denylist cứng (cred/auth/config) + ngoài `~`/`$TMPDIR` | ⚠️ | Danh sách viết lại: thêm Credential Manager/Vault/DPAPI Protect, đổi "ngoài `%USERPROFILE%`/`%TEMP%` + system roots Windows" |
| 4 | Worktree theo trạng thái git | ⚠️ | 7 kiểm tra giữ nguyên; phần "process có cwd trong đó" phải thay bằng Restart Manager/handle (mục 2.4) |
| 5 | Phát hiện đang dùng (libproc) | 🆕 | **Restart Manager** (`RmStartSession`/`RmGetList`: ai đang giữ file) + handle enumeration; đây là thứ phải viết mới hẳn |
| 6 | Dry-run trước (CleanupPlan) | ✅ | Thuần logic |
| 7 | Re-validate lúc execute (tồn tại, không bảo vệ, không đổi, không đang dùng) | ✅ | Logic giữ, các "khoá cứng" đổi theo Win32 (mục 7) |
| 8 | Thùng rác mặc định; xoá vĩnh viễn tắt sẵn; worktree qua git | ⚠️ | `IFileOperation` + `FOFX_RECYCLEONDELETE`; **cảnh báo volume không hỗ trợ Recycle Bin** (bất biến mới quan trọng) |
| 9 | Audit log `audit.jsonl` | ✅ | Ghi vào `%APPDATA%\AIDiskKeeper\audit.jsonl`, append + flush |
| 10 | Không quyền cao, không mạng, không telemetry | ⚠️ | Giữ; nhưng đọc MFT và SMART **cần quyền quản trị** → tách tính năng cần admin ra, mặc định chạy user-level |
| 11 | Phân phối: ký + hardened runtime + non-sandbox | ⚠️ | Authenticode + (tuỳ chọn) MSIX; "hardened runtime" không có khái niệm 1-1 |
| 12 | Disk map là viewer (DiskTree không bao giờ vào CleanupEngine) | ✅ | Ràng buộc kiểu dữ liệu + test giữ nguyên |
| 13 | Trùng lặp luôn giữ 1 bản; bản dùng chung storage = 0 reclaimable | ⚠️ | Logic giữ; "dùng chung storage" trên NTFS = hardlink/ReFS block clone (mục 2.1) |
| 14 | Không đọc nội dung file dataless; tắt materialize | 🆕 | **OneDrive/Cloud Files placeholder**: phát hiện qua `FILE_ATTRIBUTE_RECALL_ON_*`, reparse tag; không mở nội dung. Rất quan trọng, rủi ro cao |
| 15 | Ngoại lệ app-bundle hẹp (Trash app) | 🆕 (bỏ/thay) | Windows **không có .app**; thay bằng mô hình gỡ app registry/MSI/MSIX (mục 2.6), và trong v1 **không tự chạy uninstaller** — thiết kế an toàn khác hẳn |
| 16 | Startup: không `launchctl bootout`, chỉ trash LaunchAgent user hỏng | 🆕 | Chỉ xoá mục **trỏ file không tồn tại** trong Run key/Startup folder của **user**; không đụng HKLM/Services/Task hệ thống (mục 2.7) |
| 17 | Thư viện media + Mail là package bảo vệ | ⚠️ | Theo known-folder + kho app Photos/Groove + Outlook `.ost/.pst` (mục 2.11) |
| 18 | Lịch quét + Care Scan chỉ báo/tìm | ✅ | Giữ; lịch chạy bằng Task Scheduler hoặc trong app |
| 19 | Tool command allowlist, template, không shell | ✅ | Giữ nguyên nguyên tắc; executable dò từ đường dẫn tuyệt đối (`docker.exe`, `git.exe`), không `PATH`, không `cmd.exe` |
| 20 | Process control hẹp (SIGSTOP/SIGCONT + setpriority) | 🆕 | Job Object + hạ ưu tiên ưu tiên; suspend qua `NtSuspendProcess` rủi ro hơn, cần review kỹ (mục 2.9) |
| 21 | Log archive verify SHA-256 trước khi `unlink` | ✅ | Giữ; nén bằng thư viện .NET, verify rồi mới xoá |

**Kết luận an toàn**: 9 bất biến dịch trực tiếp, 7 đổi cơ chế, **5 phải thiết kế mới** (#5 in-use,
#14 placeholder cloud, #15 gỡ app, #16 startup, #20 process control). Năm cái này là nơi tốn công review
nhất và phải dựng lab tấn công thử (theo quy trình coding của chủ, PR xoá file/bảo mật phải chạy tấn công thử).

---

## 4. Nền tảng: so sánh & đề xuất

### 4.1 Bốn phương án

| Tiêu chí | A. C#/.NET 8 + WinUI 3 | B. C#/.NET 8 + Avalonia | C. Swift-on-Windows + UI Windows | D. Tauri/Electron |
|---|---|---|---|---|
| Độ "native" (giao diện, OS) | Cao (UI gốc WinUI) | Vừa (vẽ lại, gần gốc) | Lý thuyết cao, thực tế kém | Thấp (web view) |
| Chia sẻ code với bản Swift | Gần như 0 (viết lại) | Gần như 0 | **Chỉ phương án giữ được `DiskKeeperCore`** — nhưng xem rủi ro | 0 |
| Interop Win32 (IFileOperation, USN, SMART, Job Object) | **Xuất sắc** (`CsWin32`, P/Invoke) | Xuất sắc (cùng .NET) | Kém (Swift gọi Win32 phải tự khai báo, ít thư viện) | Phải viết sidecar native riêng |
| Hiệu năng (đọc MFT, băm trùng, index triệu file) | Cao | Cao | Cao (nếu lõi chạy được) | Lõi vẫn phải native; JS không đủ |
| Độ chín hệ sinh thái | Cao, có chỗ gồ ghề MSIX/WinUI | Rất chín, ổn định | **Thấp**: Foundation trên Windows còn thiếu, binding WinUI từ Swift gần như không có | Rất chín cho UI |
| Dễ tuyển người (VN) | Nhiều | Nhiều | **Rất ít** | Nhiều (web) |
| Test/CI trên Windows | Tốt (`dotnet test`, runner windows) | Tốt | Rủi ro (toolchain Swift Windows yếu) | Tốt cho UI, lõi vẫn khó |
| Ký & đóng gói | signtool + MSIX/WiX, chuẩn | signtool + WiX | Tự lo hết | Electron builder, nặng |

### 4.2 Đề xuất: **Phương án A** (lõi .NET class library + UI WinUI 3), dự phòng Avalonia

Lý do:

1. **Việc nặng của app là gọi Win32**, không phải vẽ UI: Recycle Bin (`IFileOperation`), USN/MFT, NVMe
   SMART (`DeviceIoControl`), Restart Manager, Job Object. .NET + `CsWin32` cho interop sạch và nhanh nhất.
2. **Hiệu năng gốc** cho index triệu file và băm trùng lặp — .NET làm tốt, Electron/JS không đủ và vẫn
   phải viết sidecar native (mất luôn ưu điểm "nhanh làm UI").
3. **Giao diện gốc** hợp một app dọn đĩa chạy thường trực (tray, menu, thông báo).
4. **Dễ tuyển + CI + ký** trên Windows đều là con đường mòn.
5. Phương án C (Swift-on-Windows) **nghe hấp dẫn vì giữ được `DiskKeeperCore`**, nhưng toàn bộ lõi đó lại
   là code gọi syscall macOS — **vẫn phải viết lại gần hết dù dùng Swift**, mà lại gánh thêm rủi ro
   toolchain Swift/Windows non và không có binding UI. Lợi ích chia sẻ gần như bằng 0 trong khi rủi ro cao
   nhất → loại.

**Vì sao không chọn B ngay:** Avalonia rất tốt và nên là **dự phòng số 1** nếu WinUI 3 + MSIX gây đau
(đóng gói, self-contained, hoặc nếu sau muốn chạy Linux). Khác biệt A↔B chỉ ở tầng UI; lõi .NET dùng
chung → **đổi từ A sang B rẻ**. Vì vậy thiết kế phải **tách lõi khỏi UI** ngay từ đầu (giống Mac tách
`DiskKeeperCore` khỏi `AIDiskKeeperUI`) để giữ quyền đổi UI.

### 4.3 Cái gì chia sẻ được với bản Swift, cái gì phải làm mới

**Chia sẻ được (là dữ liệu/thiết kế, không phải code chạy):**

- **Mô hình miền**: `ScanItem`, `RiskTier`, `ItemCategory`, `ToolID`, `ScanResult`, `CleanupPlan` — port
  1-1 sang kiểu C#.
- **Schema rule JSON (§6)** và **các file rule** `Resources/Rules/*.json` — là dữ liệu, mang sang được;
  **chỉ phải thêm tập template đường dẫn Windows** và viết lại loader.
- **Mô hình an toàn + 21 bất biến + các quyết định N1–N15, D1–D10** — kim chỉ nam thiết kế, dùng lại nguyên.
- **Nội dung giải thích (explanation)** và **chuỗi bản địa hoá vi/en** — mang sang, đổi định dạng catalog
  (String Catalog → `.resx`/`.resw`).
- **Bộ test fixture (ý tưởng)**: cây HOME giả, repo git giả, bảng quyết định — dựng lại bằng công cụ .NET.

**Phải làm mới hoàn toàn (vì bám syscall macOS):**

- Toàn bộ FS (`FileSizer`, đi cây, hardlink/clone), index (`DiskIndexer`/MFT), git exec, scanner,
  `CleanupEngine` (Recycle Bin), safety guard, in-use (Restart Manager), process control, host/system
  monitor, SSD SMART (`DeviceIoControl`), host-status writer.
- Shim `CNVMeSMART` (IOKit) → module `DeviceIoControl` mới.
- Ngoại lệ app-bundle → mô hình gỡ app Windows.
- Toàn bộ UI (WinUI 3) và đóng gói/ký (signtool/MSIX).

> Nói ngắn: **mang sang được ~ "não" (miền + rule + an toàn + chữ), phải viết lại toàn bộ "tay chân"
> (mọi thứ chạm đĩa và tiến trình).**

---

## 5. Cái gì KHÔNG nên / KHÔNG thể port y nguyên

| Mục | Vì sao | Thay bằng |
|---|---|---|
| Shim NVMe SMART qua IOKit | IOKit chỉ có trên Apple | `DeviceIoControl` NVMe/ATA SMART, hoặc tích hợp `smartctl`; cần admin |
| Ngoại lệ Trash app-bundle (bất biến 15) | Không có `.app` trên Windows | Mô hình gỡ app registry/MSI/MSIX; **v1 không tự chạy uninstaller** |
| APFS clone detection (`getattrlist` privatesize) | NTFS không có per-file CoW | Reclaimable tính lại theo hardlink + sparse (+ ReFS block clone nếu có) |
| Chính sách materialize dataless của macOS | Khác hẳn mô hình cloud của Windows | Phát hiện placeholder OneDrive/Cloud Files, không đọc nội dung |
| Full Disk Access / TCC | Windows không có TCC | ACL/UAC + Controlled Folder Access; một số tính năng cần "Run as admin" |
| launchctl/LaunchAgents | Không có launchd | Run keys + Startup folder + Task Scheduler + Services (chỉ đọc, hành động hẹp) |
| Ngữ nghĩa Thùng rác "luôn undo" | Recycle Bin không đảm bảo trên mọi volume | Kiểm tra volume trước; chặn/ cảnh báo nếu xoá sẽ vĩnh viễn |
| notarize + staple + Gatekeeper | Không có dịch vụ tương đương | Authenticode + SmartScreen reputation (EV cert được tin ngay) |
| OrbStack / Colima | Chỉ macOS/Linux | Chỉ hỗ trợ Docker Desktop (WSL2) |
| Simulator Xcode (`simctl`) | Chỉ macOS | Bỏ; thay bằng cache dev tương đương Windows nếu cần (NuGet, emulator Android…) |

---

## 6. Phân rã mốc cho bản Windows

Phỏng theo M1–M4 của Mac nhưng thêm một mốc nền tảng/spike ở đầu, vì phần nguy hiểm (xoá, in-use,
placeholder, SMART) cần chứng minh sớm.

| Mốc | Kết quả | Việc chính |
|---|---|---|
| **MW0 — Nền tảng & spike** | Chốt stack; chứng minh được các cơ chế rủi ro | Dựng solution .NET (lõi + UI tách rời); spike: `IFileOperation` Recycle Bin (gồm phát hiện volume không hỗ trợ), phát hiện placeholder OneDrive, `DeviceIoControl` NVMe SMART, Restart Manager in-use; port mô hình miền + loader rule với template Windows |
| **MW1 — MVP** | Quét chỉ đọc dữ liệu công cụ AI trên đường dẫn Windows, có tier + giải thích; dry-run + Recycle Bin + audit log; app đóng gói chạy được | RuleScanner + rule JSON Windows; safety guard Windows (denylist + Credential Manager/DPAPI); CleanupEngine (IFileOperation); UI shell + cleanup sheet; onboarding (quyền) |
| **MW2 — Git-aware & mở rộng** | Worktree theo trạng thái git; build artifact; model (Ollama/HF/LMStudio); Docker (WSL2); system junk; in-use; breakdown | git.exe exec; attribute process↔worktree (Restart Manager/handle); DockerScanner qua named pipe; InUseAdjuster (Restart Manager) |
| **MW3 — Nền & hoàn thiện** | Tray icon + popover; lịch quét + thông báo; user rules/ignore; history viewer; cache hiệu năng (MFT/USN); ký Authenticode trong CI | Tray `NotifyIcon`; Task Scheduler hoặc lịch trong app; USN incremental; CI signtool + MSIX (chờ chứng chỉ) |
| **MW4 — Bộ quản lý đĩa** | Disk map/index (MFT), large & old, duplicates, uninstaller (registry/MSI/MSIX + leftover), startup items, system junk II, storage overview (SMART), Care Scan | DiskIndexer đọc MFT (dự phòng đi cây); layout treemap (port thuần geometry — **phần này gần như port 1-1 vì không chạm OS**); DuplicateFinder (hardlink/ReFS); AppInventory (registry) |

Ghi chú: **tầng geometry disk-map (`Map/`) là thuần toán học, không chạm OS** → đây là phần hiếm hoi có
thể port gần 1-1 từ Swift sang C#. Phần ký Authenticode **chờ mua chứng chỉ code-signing**, song song với
việc Mac chờ tài khoản Apple Developer.

---

## 7. Rủi ro (trọng tâm an toàn)

| Rủi ro | Mức | Giảm thiểu |
|---|---|---|
| **Xoá vĩnh viễn ngoài ý muốn** vì volume không hỗ trợ Recycle Bin (ổ mạng, USB, volume tắt Recycle Bin) | 🔴 cao | Trước mỗi lần xoá, kiểm tra volume có `\$Recycle.Bin` dùng được; nếu không, **không coi là xoá được hoàn lại** → chặn hoặc bắt xác nhận lần hai; audit ghi rõ |
| **Vô tình tải placeholder OneDrive về** (đầy đĩa, tốn mạng) khi quét/băm | 🔴 cao | Phát hiện `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`/`RECALL_ON_OPEN` + reparse tag cloud; **không bao giờ mở nội dung** file như vậy; chỉ dùng metadata (bất biến 14 Windows) |
| **Gỡ app sai/hỏng hệ thống** (chạy uninstaller tuỳ ý, cần quyền cao, không undo) | 🔴 cao | v1 **không tự chạy uninstaller**; chỉ liệt kê + mở "Apps & Features" hoặc hiện lệnh; chỉ tự dọn leftover trong thư mục user; không đụng MSIX hệ thống |
| **Xoá nhầm credential Windows** (DPAPI/Credential Manager/Vault) → mất mật khẩu đã lưu | 🔴 cao | Thêm cứng vào denylist: `Microsoft\Credentials`, `Microsoft\Vault`, `Microsoft\Protect`, `.ssh/.aws/.gnupg`… |
| **Tắt nhầm startup/dịch vụ hệ thống** làm máy không khởi động đúng | 🔴 cao | Startup chỉ-đọc; hành động duy nhất = xoá mục trỏ file không tồn tại trong Run key/Startup folder **của user**; không đụng HKLM/Services/Task hệ thống |
| **Treo tiến trình** khi suspend qua `NtSuspendProcess` (API không chính thức, deadlock nếu giữ lock) | 🟡 | Ưu tiên Job Object + hạ ưu tiên; suspend chỉ cho tiến trình cùng user người dùng chọn, luôn auto-resume, re-verify danh tính |
| Protected-paths **thiếu sót** vì không gian Windows khác (ví dụ Outlook `.ost`, hồ sơ trình duyệt) | 🟡 | Rà danh sách bảo vệ trên máy Windows thật; test theo bảng; mặc định fail-closed |
| Cần **quyền quản trị** cho MFT/SMART/USN | 🟡 | Tách tính năng cần admin; mặc định chạy user-level, chỉ xin nâng quyền khi dùng tính năng đó và giải thích |
| Đường dẫn Windows (`\`, phân biệt hoa/thường tuỳ volume, MAX_PATH, UNC, junction) | 🟡 | Dùng path dài `\\?\`, chuẩn hoá, chặn reparse/junction như Mac chặn symlink |
| **Chưa xác minh đường dẫn thật** của các công cụ AI/model trên Windows | 🟡 | MW0 phải xác minh trên máy Windows có cài các công cụ đó trước khi khoá rule |

---

## 8. Câu hỏi chờ chủ quyết

1. **Nền tảng**: duyệt Phương án A (.NET 8 + WinUI 3, lõi tách rời), hay muốn Avalonia (B) để mở đường Linux?
2. **Gỡ app v1**: đồng ý v1 **không tự chạy uninstaller** (chỉ liệt kê + mở Apps & Features) cho an toàn?
3. **Quyền quản trị**: chấp nhận một số tính năng (MFT nhanh, SMART) cần "Run as admin", mặc định chạy user-level?
4. **Phạm vi runtime Docker**: chỉ Docker Desktop (WSL2), bỏ OrbStack/Colima — đúng không?
5. **Chứng chỉ ký**: dự định mua OV hay EV code-signing cert (EV được SmartScreen tin ngay)?

---

## 9. Mốc đo (key results) cho mục tiêu "bản Windows"

Mỗi mốc là **một con số hoặc CÓ/KHÔNG mà conductor tự kiểm được bằng `gh`/`git`**, kèm đích và lý do.
Ba mốc KR2–KR4 **chỉ đo được sau khi chốt nền tảng** (câu hỏi §8.1), vì chưa chốt thì chưa có repo/thư mục
code bản Windows để đếm.

| KR | Phát biểu | Kiểu | Đích | Kiểm bằng | Phụ thuộc chốt nền tảng? |
|---|---|---|---|---|---|
| **KR1** | Tài liệu thiết kế này được chủ **duyệt** | CÓ/KHÔNG | CÓ | `gh pr view 171 --json reviewDecision,state` → `APPROVED`/merged; hoặc `gh pr list --search "windows-port"` | Không (đo được ngay) |
| **KR2** | Số **scanner lõi đã port** / tổng cần cho bản Windows | Số (x/N) | ≥ **7/9** cuối MW2 (AI tools, worktree, artifact, models, docker, large-files, duplicates); 2 còn lại (apps, startup) ở MW4 | `git ls-files 'src/**/*Scanner*.cs'` trên repo/thư mục Windows, đếm so với danh sách §1.2 | **Có** |
| **KR3** | **Core Windows build + test CI xanh** | CÓ/KHÔNG | CÓ | `gh run list --branch <nhánh Windows> --workflow ci` → `conclusion=success`; hoặc `gh pr checks <PR MW1>` | **Có** |
| **KR4** | Có **bản Windows chạy quét chỉ-đọc được** (MVP MW1) | CÓ/KHÔNG | CÓ | PR MW1 merged (`gh pr list --state merged --search "MW1"`) **và** CI build ra artifact chạy được (`gh run download`) | **Có** |

Lý do từng mốc:

- **KR1** là cổng: theo quy trình coding của chủ, thiết kế phải được model mạnh/chủ duyệt **trước khi** code.
  Đây là mốc duy nhất đo được ngay hôm nay.
- **KR2** đo tiến độ port phần "tay chân" (các scanner), phần tốn công nhất và là giá trị cốt lõi của app.
  Đặt 7/9 vì apps + startup là 2 scanner rủi ro-cao nhất, dời sang MW4 để làm kỹ và dựng lab tấn công thử.
- **KR3** bảo đảm lõi Windows **có kiểm thử tự động và CI** như bản Mac ("main xanh mọi PR"), không chỉ chạy
  được trên máy một người.
- **KR4** là mốc "chạy thử được": người dùng mở app Windows, quét chỉ-đọc, thấy tier An toàn/Cần xem/Giữ lại
  và phần giải thích — đúng triết lý an toàn của bản Mac, chưa cần xoá/ký.

> Ký Authenticode + đóng gói ký **không nằm trong KR** ở giai đoạn này: nó **chờ mua chứng chỉ code-signing**,
> song song với việc bản Mac chờ tài khoản Apple Developer (sẽ báo khi xong).
```
