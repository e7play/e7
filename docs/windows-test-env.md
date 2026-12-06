# Windows 测试环境（QEMU/KVM 里的 Windows 10 LTSC 评估版）

用来在 Linux 宿主机上实测 `dist/e7-win32-x64-*-portable.zip`：虚拟机窗口直接开在你的桌面上（`DISPLAY=:0`），客机机里的 e7 客户端连宿主机上跑着的实例（http://localhost:18080）。2026-12-05 无人值守安装，2026-12-06 用 1.7.0 便携版跑通登录页。

## 文件（`vm/`）

| 文件 | 作用 |
|---|---|
| `win10.sh` | 启动脚本。**有 `vm/.installed` 就从硬盘启动；没有就从 ISO 重新安装（会清空整块盘，约 15 分钟）** |
| `win10.qcow2` | 系统盘（虚拟 64 GB，实际约 21.5 GB），Windows 10 企业评估版 LTSC 2021 x64，zh-CN |
| `win10-ltsc-eval.iso` | 安装 ISO（5 GB，Microsoft 评估中心），只在重装时需要 |
| `autounattend.xml` / `.iso` | 应答文件：账号 `e7`、计算机名 `e7-win`、自动登录 3 次、首次登录把 `127.0.0.1:18080` 转发到 `10.0.2.2:18080`、显示文件扩展名 |
| `.installed` | "已装好"标记。删掉它 = 下次启动重装 |
| `win10.log` | QEMU 的 stdout/stderr（后台启动时重定向进来） |
| `win10-qmp.sock` | QEMU QMP 套接字，脚本控制用（见下） |
| `qmon.py` | 通过 QMP 发按键 / 截屏：`mon`、`key`、`type`、`shot`、`status` |
| `screen.sh` | 截屏 + 粗略亮度图 + tesseract OCR（没有图像模型时用它"看"屏幕） |
| `shots/` | 截图（运行时产物，可随时删） |
| `serve-dist.sh` | `python3 -m http.server 8090 --bind 0.0.0.0 --directory dist`，客机机从 http://10.0.2.2:8090 拉构建 |
| `e7-guest-setup.ps1` | 客机机里的安装脚本；serve-dist 启动时把它软链进 `dist/`（dist/ 不进 git），客机机从 http://10.0.2.2:8090/e7-guest-setup.ps1 拉取，见「推送新构建」 |

## 启动 / 停止

```bash
vm/win10.sh                                   # 前台启动，窗口出现在桌面（KVM，4 vCPU，3 GB 内存）
vm/win10.sh >> vm/win10.log 2>&1 &            # 后台启动（agent / 脚本里用）
python3 vm/qmon.py status                     # VM status: running
python3 vm/qmon.py mon system_powerdown       # 正常关机：相当于按电源键，Windows 自己关（e7 开着也能关）
pkill -f 'qemu-system-x86_64 -enable-kvm'     # 硬断电（只建议在客机机卡死时用）
```

- 窗口是 QEMU 的 GTK 窗口（`-display gtk,window-close=off`，没有关闭按钮，防止误点断电）；菜单 **Machine → Power Down** 也是正常关机，**Machine → Quit** 是硬断电。
- 启动了就**不要**在没有 `vm/.installed` 的情况下运行 `win10.sh`——那会从 ISO 重装并清空系统盘。要重置系统才这么做：`rm vm/.installed vm/win10.qcow2 && vm/win10.sh`。
- 需要 `/dev/kvm` 可读写（本机是 666）和 `DISPLAY=:0`；没有图形界面时把 `-display gtk,window-close=off` 换成 `-display none`，其余操作全部走 `qmon.py`。
- 时钟：`-rtc base=localtime`（2026-12-06 加的，之前客机机时间慢 8 小时）。

## 客机机账号

| 项 | 值 |
|---|---|
| 用户名 / 密码 | `e7` / `e7Pass!123`（Administrators 组，UAC 默认开着） |
| 计算机机名 | `e7-win` |
| 登录 | 应答文件里的自动登录只有 3 次，已用完。锁屏界面按 **Enter**（或点一下）→ 输入密码 → Enter |
| 输入法 | 微软拼音，默认英文模式（托盘显示"英"）。`qmon.py type` 直接打英文字符没问题；若切到了中文模式按一下 Shift |
| 激活 | 评估版（EnterpriseSEval），`slmgr /xpr` → "Windows 处于通知模式"，右下角有"激活 Windows / Windows 许可证已过期"水印。不影响测试 |

## 网络

QEMU 用户态网络（slirp），不需要 root，也没有 bridge：

| 方向 | 地址 | 说明 |
|---|---|---|
| 客机机 → 宿主机 | `10.0.2.2` | **宿主机上只监听 127.0.0.1 的服务也能访问**（slirp 把它转到宿主机 loopback；实测 `ss` 能看到 qemu 进程连到 `127.0.0.1:18080`） |
| 客机机 → 宿主机 dist 服务 | `http://10.0.2.2:8090` | `vm/serve-dist.sh` |
| 客机机 → 外网 | 经 slirp NAT | 可以上网，测试时不需要 |
| 宿主机 → 客机机 | 不通 | 没配 hostfwd；要的话在 `win10.sh` 的 `-netdev user,id=n0` 后加 `,hostfwd=tcp::3389-:3389` 并在客机机里开远程桌面 |
| 客机机内 `localhost:18080` | → `10.0.2.2:18080` | 应答文件建的 portproxy（`netsh interface portproxy show all` 可见），网页端写死的 `http://localhost:18080/api` 因此也能用 |

桌端连宿主机实例靠 **`E7_WEB_URL=http://10.0.2.2:18080`**，安装脚本已经写成用户级环境变量（等同 `setx E7_WEB_URL http://10.0.2.2:18080`）。

## 推送新构建到客机机

1. 在 `desktop/` 打包，得到 `dist/e7-win32-x64-<版本>-portable.zip`（见 [desktop-build.md](desktop-build.md)）。版本号变了就改 `vm/e7-guest-setup.ps1` 里的 `$zipName`。
2. 宿主机启动 dist 服务（保持运行）：
   ```bash
   vm/serve-dist.sh &          # 或者作为后台任务，日志里能看到客机机的每次 GET
   curl -sI http://127.0.0.1:8090/ | head -1
   ```
3. 客机机里 **Win+R** 输入（或在宿主机上替它输入，见下一节）：
   ```
   powershell -NoProfile -c "irm http://10.0.2.2:8090/e7-guest-setup.ps1|iex"
   ```
   脚本做这些事：结束正在跑的 e7 → 下载 zip（校验 sha256 记到 `C:\e7\installed.txt`）→ 解压并用 robocopy /MIR 同步到 `C:\e7` → 写用户环境变量 `E7_WEB_URL` → 生成 `C:\e7\run-e7.cmd`（只对子进程设变量的启动器）→ 以 `--enable-logging=file --log-file=C:\e7\chromium.log` 启动 `C:\e7\e7.exe`，主进程 stdout/stderr 写到 `C:\e7\e7.out.txt` / `e7.err.txt`。
   每一步都会 GET 一次 `http://10.0.2.2:8090/__status?step=...`（返回 404 是正常的），所以**在 serve-dist 的日志里就能看到进度**，连 e7 启动后的日志（`e7.err.txt` + `e7.out.txt` + `chromium.log`）也会按 600 字符一块 URL 编码后回传（`step=console[0]: …`，拼接后 `URL decode` 即可；最近一次的结果另存在 `vm/last-guest-console.txt`）：
   ```
   "GET /e7-guest-setup.ps1" 200
   "GET /e7-win32-x64-1.7.0-portable.zip" 200
   "GET /__status?step=downloaded%20158521538%20bytes" 404
   "GET /__status?step=installed%20128e0bc2..." 404
   "GET /__status?step=running%20pid%3D..." 404
   "GET /__status?step=console-length%3A%202566" 404
   "GET /__status?step=console%5B0%5D%3A%20(node:604)%20..." 404
   ```
4. 之后手动启动：资源管理器打开 `C:\e7`，双击 `e7.exe`（或 `run-e7.cmd`）。便携版的日志应只有 `[updater] skipped: not a Squirrel install (portable build)`；GPU 进程的几条 `direct_composition_support.cc` / `command_buffer_proxy_impl.cc` 报错是虚拟机没有显卡加速导致的，可以忽略。

## 从宿主机脚本操作客机机（`qmon.py`）

```bash
python3 vm/qmon.py status                         # info status
python3 vm/qmon.py key win-r                      # 组合键：meta_l-r；'win' 是 meta_l 的别名
python3 vm/qmon.py type 'notepad'                 # 逐键输入（US 布局，含 shift 组合），约 10 字符/秒
python3 vm/qmon.py key ret
python3 vm/qmon.py key ctrl-alt-delete
python3 vm/qmon.py shot vm/shots/x.png            # 截屏（screendump → PNG，需要 Pillow）
vm/screen.sh x                                   # 截屏 + 亮度字符画 + OCR（tesseract，eng+chi_sim）
```

一键推送：```bash
python3 vm/qmon.py key win-r; sleep 2; python3 vm/qmon.py type 'powershell -NoProfile -c "irm http://10.0.2.2:8090/e7-guest-setup.ps1|iex"'; python3 vm/qmon.py key ret
```

让客机机把文字结果送回宿主机：把输出拼进一个指向 8090 的 URL，它就会出现在 serve-dist 日志里，例如
`powershell -c "irm ('http://10.0.2.2:8090/__g?'+[uri]::EscapeDataString((cscript //nologo c:windowssystem32slmgr.vbs /xpr|Out-String)))"`。

## 怎么确认客机机真的连上了宿主机实例

```bash
ss -tnp | grep qemu | grep ':18080'                        # slirp 替客机机发起的连接（应有多条 ESTAB）
docker logs --since 5m deploy-web-1 | grep -F 'Electron/'   # 客户端 UA：... e7/1.7.0 ... Electron/44.6.0，referer http://10.0.2.2:18080/
vm/screen.sh app | grep -E 'Welcome back|Forgot password'   # 登录页文案（OCR）
```

## 已知限制

- **评估版会过期**：到期后 Windows 每小时自动重启、桌面变黑。评估版无法用 KMS 密钥激活（当前就是"通知模式"+ 水印），过期就按上面「启动 / 停止」重装（15 分钟，无人值守）。
- **UAC**：`e7` 是普通管理员，UAC 开着。「加入组网」时主进程用 `Start-Process -Verb RunAs` 起 `easytier-core`，每次都会弹 UAC 确认（这是预期行为，正好用来验证提权流程）；TUN 驱动在虚拟机里未验证。
- **没有代码签名**：浏览器下载的 zip 解压出来的 `e7.exe` 带 Mark-of-the-Web，首次运行 SmartScreen 会拦（"Windows 已保护你的电脑" → 更多信息 → 仍要运行）。脚本推送的副本没有 MotW，不弹。
- 没装 Discord：主进程 discord-rpc 报一条 `Could not connect` 的 UnhandledPromiseRejection 警告，无功能影响。
- 分辨率跟随 QEMU 窗口（默认 std VGA，Microsoft 基本显示适配器），当前 1920×1200；没有剪贴板 / 拖拽 / 文件共享，文件只能走 serve-dist 或 portproxy。
- 客机机里没有 guest agent，不能 `guest-exec`；一切自动化都靠 QMP 按键 + 截屏 OCR。
- 自动更新在便携版里是跳过的（`[updater] skipped`），要测 Squirrel 安装/更新只能在 Windows 上打安装包（见 desktop-build.md）。
