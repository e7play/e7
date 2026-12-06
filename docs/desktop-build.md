# 桌面端打包说明（Linux / Windows）

基于 for-desktop（Electron 44）的 e7 fork，`desktop/` 仓库 `e7` 分支。

## 产物（dist/）

| 文件 | 说明 |
|---|---|
| `e7-linux-x64-1.7.0.zip` | 解压后 `./e7` 直接运行 |
| `e7-win32-x64-1.7.0-portable.zip` | 解压后 `e7.exe` 直接运行（便携版，无安装器、无自动更新） |

两个包都**默认连接 `http://localhost:18080`**（本地实例）。指向别的实例：设置环境变量 `E7_WEB_URL=https://你的域名` 再启动（启动器读运行时环境变量，不用重新打包）。当前产物对应的源码提交和 sha256 见下面「构建记录」。

## 和上游的差异（desktop 仓库 e7 分支）

- 品牌：名称 / 可执行名 / 协议名都是 `e7`，图标是脚本生成的占位图标（`assets/desktop/`，去掉了指向 Stoat 品牌资产的子模块）
- 深链：`e7://room/<id>/join` → 网页路由 `/room/<id>/join`
- 加载地址：`E7_WEB_URL`
- Discord RPC 仍指向 stoat.chat（待清理）

## 怎么打

```bash
cd desktop
export ELECTRON_MIRROR=https://npmmirror.com/mirrors/electron/
export CI=true                                       # 没有 TTY 时 pnpm 想重建 node_modules 会提示确认，CI=true 让它直接做
npx -y pnpm@11.3.0 install --frozen-lockfile         # package.json 钉的是 pnpm 11.17.0，npx 会自动切过去
npx electron-forge make --targets=zip                # Linux zip → out/make/zip/linux/x64/e7-linux-x64-<版本>.zip → 拷到 dist/
npx electron-forge package --platform=win32 --arch=x64   # Windows 便携目录 out/e7-win32-x64/ → 手动 zip（顶层目录 e7-win32-x64/）
( cd out && zip -qr ../../dist/e7-win32-x64-<版本>-portable.zip e7-win32-x64 )
```

刷新 `run/e7-linux-x64` 直接用 `./run-desktop.sh` 的逻辑（zip 比解压出来的 `e7` 新就重新解压）。

## 构建记录

| 日期 | 产物 | 大小 | sha256 | 来源 |
|---|---|---|---|---|
| 2026-12-06 02:12 | `e7-win32-x64-1.7.0-portable.zip` | 158 521 538 B | `128e0bc2baaa3500adf16ff763dc0ac2d67b283c62421dbcd83fe332ab246e33` | desktop `03ce468` + `src/main.ts` 自动更新修复 + `src/native/rooms.ts` / `src/world/window.ts` Tailscale/Headscale sidecar（当前工作区，未提交） |
| 2026-12-06 02:12 | `e7-linux-x64-1.7.0.zip` | 123 650 178 B | `f79fa125bb5365f6dbcd543d6d75fd816f58f3664bad85d6e82b119fbd16746a` | 同上 |
| 2026-12-06 01:24（已被替换） | `e7-win32-x64-1.7.0-portable.zip` | 158 518 287 B | `b0ce5c65b3dea6def9563fd67a8cec5cc0668b3a4b69065a6c0abd3658f2b35d` | `03ce468` + 仅 `main.ts` 自动更新修复 |
| 2026-12-06 01:24（已被替换） | `e7-linux-x64-1.7.0.zip` | 123 646 909 B | `8a9c9652e8a75fd58c0493004d891cdcb34367b31420d425fcac869966409138` | 同上 |

- 两个包都在 Linux 宿主机上打（electron 44.6.0，npmmirror 镜像），日志在 `run/build-*.log`；2026-12-05 20:50 的旧包来自同一提交 `03ce468`（win32 sha256 `cc43624c…`）。工作区里 `main.ts` / `rooms.ts` / `window.ts` 的改动提交后，这张表的"来源"应改成新的提交号。
- `src/main.ts` 修复：上游对所有非 Linux 平台无条件调用 `update-electron-app`，便携版没有 `Update.exe`，Windows 下启动就报 `updater error Error: Can not find Squirrel` + UnhandledPromiseRejection，而且 feed URL 仍是 `package.json` 里的 `stoatchat/desktop`。现在只有在 Squirrel 安装目录（`e7.exe` 上一级有 `Update.exe`）**且**设置了 `E7_UPDATE_REPO=owner/repo` 才启用更新，否则打印 `[updater] skipped: …`。
- Windows 便携版已在 Windows 测试虚拟机里实测（见 [windows-test-env.md](windows-test-env.md)）：能启动、从宿主机实例加载登录页，更新器报错消失，只剩 `[updater] skipped` 日志。主进程完整输出里只有两类与 e7 无关的噪音：`discord-rpc` "Could not connect"（虚拟机没装 Discord）和 Chromium 的 GPU 进程报错（`GetGpuDriverOverlayInfo` / `IDCompositionDevice4` / `CreateCommandBuffer`，虚拟机只有基本显示适配器）；Tailscale sidecar 的代码没有产生任何报错。

## Windows 安装包与签名

- Squirrel 安装包（`maker-squirrel`）**只能在 Windows 上打**：GitHub Actions `windows-latest`（配置已有，改 iconUrl 即可）。Linux 上试过 `make --targets=squirrel`：Forge 直接拒绝（"Could not find any make targets configured for the linux platform"），底层 `electron-winstaller` 要 .NET + PowerShell，光有 wine 不够。
- 代码签名：Windows EV/OV 证书，否则 SmartScreen 拦；macOS 需 Developer ID + 公证
- 自动更新：squirrel + GitHub Releases（需要设置 `E7_UPDATE_REPO`，否则跳过）；便携版没有，启动日志会明确写 `[updater] skipped`

## 组网 sidecar（1.7.0 起）

「加入组网」→ 桌面端主进程：拉 `/e7/runtime/manifest` → 下载 EasyTier（sha256 校验）→ 解压到 `~/.e7/runtime/easytier/<版本>/` → Linux 首次 `pkexec setcap cap_net_admin,cap_net_raw+eip`（每版本一次，会弹认证）→ 起 `easytier-core` → 状态经 IPC 回传页面（每 30 秒心跳到 `/rooms/:id/members/@me/heartbeat`）→ 每 30 秒检查该 TUN 接口上是否出现房间 /24 之外的路由，有则杀掉（防跨境）。离开 / 退出应用时结束进程。
`e7://room/<id>/join` → 网页路由 `/room/:id/join` 自动走同一条路。浏览器里「加入组网」退化为显示命令。
沙箱/无 TUN 环境可用 `E7_SKIP_CAP=1` 跳过提权（仅供测试）。

## 还没进去的
- 成员列表的 ping / 直连-中继（需要解析 easytier-cli 输出）、Windows 的路由兜底、Headscale（P2）
- macOS：icon.icon 没生成
