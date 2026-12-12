# 桌面端打包说明（Linux / Windows）

基于 for-desktop（Electron 44）的 e7 fork，`desktop/` 仓库 `e7` 分支。

## 产物（dist/）

| 文件 | 说明 |
|---|---|
| `e7-linux-x64-1.7.0.zip` | 解压后 `./e7` 直接运行 |
| `e7-win32-x64-1.7.0-portable.zip` | 解压后 `e7.exe` 直接运行（便携版，无安装器、无自动更新） |

两个包都**默认连接 `http://localhost:18080`**（本地实例——这是本机不设 `E7_WEB_URL` 直接打包的结果）。指向别的实例有两条路：① **运行时**设置环境变量 `E7_WEB_URL=https://你的域名` 再启动，不用重新打包；② **构建时**设置 `E7_WEB_URL`，地址就作为默认值烘进包里（GitHub Actions 读仓库变量 `E7_WEB_URL`，见下面「用 GitHub Actions 出包」）。当前产物对应的源码提交和 sha256 见下面「构建记录」。

## 和上游的差异（desktop 仓库 e7 分支）

- 品牌：名称 / 可执行名 / 协议名都是 `e7`，图标是脚本生成的占位图标（`assets/desktop/`，去掉了指向 Stoat 品牌资产的子模块）
- 深链：`e7://room/<id>/join` → 网页路由 `/room/<id>/join`
- 加载地址：`E7_WEB_URL`（运行时环境变量优先；构建时的 `E7_WEB_URL` 经 `vite.main.config.ts` 的 `define` 成为包内默认值 `__E7_DEFAULT_WEB_URL__`，更新通道 `E7_UPDATE_REPO` 同理 → `__E7_UPDATE_REPO__`）
- Discord RPC 仍指向 stoat.chat（待清理）

## 怎么打

要把实例地址 / 更新通道烘进包里，在 `make` / `package` 前面加 `E7_WEB_URL=https://你的域名 E7_UPDATE_REPO=owner/repo`（不设 = 运行时回退链，见上；CI 两个都设）。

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

- Squirrel 安装包（`maker-squirrel`）**只能在 Windows 上打**——已接成 GitHub Actions 的 `windows-latest`（见「用 GitHub Actions 出包」）。Linux 上试过 `make --targets=squirrel`：Forge 直接拒绝（"Could not find any make targets configured for the linux platform"），底层 `electron-winstaller` 要 .NET + PowerShell，光有 wine 不够。
- 代码签名：Windows EV/OV 证书，否则 SmartScreen 拦；macOS 需 Developer ID + 公证
- 自动更新：Squirrel + GitHub Releases，查询走 Electron 的公共服务 `https://update.electronjs.org`，通道 = `E7_UPDATE_REPO`（CI 构建烘的是本 fork；不设则跳过）；便携版没有，启动日志会明确写 `[updater] skipped`。细节见「用 GitHub Actions 出包」

## 用 GitHub Actions 出包

Workflow：`desktop/.github/workflows/e7-desktop.yaml`（fork `e7play/for-desktop`，跑在 `e7` 分支的提交上）。触发：**push 到 `e7` 分支**、**推 tag**（`e7-v*` 或 `v*`）、**手动触发**（Actions → e7 desktop → Run workflow）。两个 job 并行，各自把成品放到 `dist/` 再上传：

| runner | 做什么 | artifact（保留 14 天） |
|---|---|---|
| `windows-latest` | `npx electron-forge make --targets=squirrel.windows`；再用 PowerShell `Compress-Archive` 把打包目录 `out/e7-win32-x64/` 压成便携版（顶层目录 `e7-win32-x64/`） | `e7-desktop-win32-x64`：`e7-setup.exe`（安装器）、`RELEASES` + `e7-1.7.0-full.nupkg`（Squirrel 更新源）、`e7-win32-x64-1.7.0-portable.zip`、`SHA256SUMS-win32-x64` |
| `ubuntu-latest` | `npx electron-forge make --targets=zip --arch=x64` | `e7-desktop-linux-x64-zip`：`e7-linux-x64-1.7.1.zip`；`e7-desktop-linux-x64-sha256sums` |
| `ubuntu-latest`（**交叉打包**，`continue-on-error`，失败不拖累 x64 发版） | `… --arch=arm64`，`npm_config_arch=arm64` | `e7-desktop-linux-arm64-zip`：`e7-linux-arm64-1.7.1.zip` + sha256sums。已知限制：`node-pipewire` 没有 arm64 预编译，Wayland 屏幕共享音频在 arm64 上不可用（模块懒加载 + try/catch，不影响启动） |

- 只推分支 / 手动触发：只出 artifacts（run 页面底部下载）。**推 tag** 时两个 job 都成功后，再由 release job 建一个 GitHub Release（名字 = tag 名，自动生成 release notes），把上面全部文件作为 assets 附上。
- 每次构建都会把烘进去的实例地址 / 更新通道打到日志里（"Show the baked-in defaults" 步骤），没有烘进去会直接失败。
- 这个 workflow **还没有在 GitHub 上真正跑过**（本地只验证了 Linux zip 这条链和 actionlint）。它不签名、不打包 macOS（没有 Developer ID，icon.icon 也没生成）、不生成增量包（`remoteReleases` 没配，每次都是 full nupkg）。

### 实例地址怎么烘进去的

构建时读两个环境变量，由 `vite.main.config.ts` 的 `define` 替换成主进程里的常量（`__E7_DEFAULT_WEB_URL__` / `__E7_UPDATE_REPO__`），所以**同一个包**换实例不用重新打包，运行时优先级：

`--force-server=<url>` > 运行时环境变量 `E7_WEB_URL` > 构建时烘进去的地址 > `http://localhost:18080`（给 `electron-forge start` 留的）。

- `E7_WEB_URL`：workflow 里取**仓库变量 `E7_WEB_URL`**，填你的实例地址（如 `https://chat.example.com`）。没配 → 烘进去的是空串 → 运行时按上面的链回退（没设环境变量就是 localhost）。
- `E7_UPDATE_REPO`：固定 = `github.repository`（当前是 `e7play/for-desktop`），应用内更新器用它查 release；运行时环境变量 `E7_UPDATE_REPO` 仍然可以覆盖。
- Squirrel 安装包的 `iconUrl`（`forge.config.ts`）= `<E7_WEB_URL>/assets/web/icon.ico`，Squirrel 安装时从那里取「程序和功能」里显示的图标；所以**要出安装包就把 `E7_WEB_URL` 配上**，没配时图标地址是 localhost（只影响图标，不影响安装）。
- 本地手动烘地址：`E7_WEB_URL=https://chat.example.com npx electron-forge make --targets=zip`。启动日志第一行会打印 `[e7] loading web app from <地址>`，可以用它确认某个包装的是哪个实例。

### Squirrel 自动更新怎么工作

1. 用 `e7-setup.exe` 装的版本（per-user，装到 `%LocalAppData%\e7\`，带 `Update.exe`）才启用更新器；便携版没有 `Update.exe`，日志只会写 `[updater] skipped: not a Squirrel install`。
2. 更新器是 `update-electron-app`：feed 固定走 **Electron 官方的公共服务** `https://update.electronjs.org/<E7_UPDATE_REPO>/win32-x64/<当前版本>`。它用 GitHub API 列这个仓库的 Releases，取最新 release 的 `RELEASES` 文件回给 Squirrel，Squirrel 按 `RELEASES` 里的 sha512 校验并下载 `e7-<版本>-full.nupkg`，下次启动切到新版本。启动后立即检查一次，之后每 10 分钟一次；下载完弹系统通知 "Update Available"，重启应用即完成更新。
3. 硬性条件（缺一个客户端就永远"没有更新"）：
   - **仓库必须公开**：公共服务不带 token 调 GitHub API，私有仓库一律查不到。
   - **tag 必须是纯 SemVer：`v1.7.0`**（或 `1.7.0`）。公共服务对每个 release 做 `semver.valid(tag_name)`，`e7-v1.7.0` 这种直接跳过。要自动更新就推 `v1.7.0`；`e7-v1.7.0` 打出来的文件一样，但只能手动下载。
   - release 不能是 draft / prerelease；同一个 release 里要同时有 `RELEASES`、`*-full.nupkg`、`e7-setup.exe`（workflow 的 release job 保证三样一起传）。
   - 客户端版本（`package.json` 的 `version`）必须小于 release tag 的版本，所以**发版流程**：先改 `desktop/package.json` 的 `version` → 提交到 `e7` 分支 → `git tag v1.7.1 && git push origin v1.7.1` → workflow 跑完（未在 GitHub 上实测，估计 10–15 分钟）→ Releases 页面出现 `v1.7.1` 和 7 个文件。
4. 签名：没有证书也能装、也能更新（Squirrel 只在旧安装带签名时才校验新包签名；一旦用证书签了安装包，之后的更新包也必须用同一证书签）。未签名的 `e7-setup.exe` 第一次运行会被 SmartScreen 拦（"Windows 已保护你的电脑" → 更多信息 → 仍要运行）。

`https://update.electronjs.org` 是第三方（Electron 项目）的公共服务，有缓存，发布后不会立刻生效；用它意味着实例的更新检查要经过它。以后要完全自主，可以自建静态 `RELEASES` 源（`update-electron-app` 的 `updateSource: { type: StaticStorage, baseUrl }`，由实例的 Caddy 提供同名文件）——还没做（应记进 docs/decoupling.md 的待办）。

### GitHub 上要做的一次性设置

1. **启用 Actions**：fork 默认关闭。打开 <https://github.com/e7play/for-desktop/actions>，点 "I understand my workflows, go ahead and enable them"。之后推 `e7` 分支或 tag 就会自动构建。
2. **禁用上游自带的 8 个 workflows**（Actions 页面左侧点选 → 右上 `…` → *Disable workflow*；只留 `e7-desktop.yaml`）。它们针对上游 `stoatchat`：要 Stoat 的签名 secrets / GitHub App、要我们没有的 self-hosted runner、往上游仓库发 Release：
   `build.yml`（mise + lint）、`multiplatform_build.yml`、`build_appimage.yml`（archlinux 容器）、`release-please.yml`（往上流传 release）、`release-webhook.yml`、`git-town.yml`、`validate-metadata.yml`、`validate-pr-title.yml`。
3. **仓库变量 `E7_WEB_URL`**：Settings → Secrets and variables → Actions → **Variables** → New repository variable，名字 `E7_WEB_URL`，值 = 实例地址（`https://你的域名`）。不配就出的包默认连 `http://localhost:18080`。
4. **仓库公开**，否则自动更新不可用（文件仍可手动下载）。
5. 发 Release 用的是 workflow 自带的 `GITHUB_TOKEN`（已在 workflow 里声明 `contents: write`），不用额外配 secret，也不用改 Settings → Actions → General → Workflow permissions。

## 组网 sidecar（1.7.0 起）

「加入组网」→ 桌面端主进程：拉 `/e7/runtime/manifest` → 下载 EasyTier（sha256 校验）→ 解压到 `~/.e7/runtime/easytier/<版本>/` → Linux 首次 `pkexec setcap cap_net_admin,cap_net_raw+eip`（每版本一次，会弹认证）→ 起 `easytier-core` → 状态经 IPC 回传页面（每 30 秒心跳到 `/rooms/:id/members/@me/heartbeat`）→ 每 30 秒检查该 TUN 接口上是否出现房间 /24 之外的路由，有则杀掉（防跨境）。离开 / 退出应用时结束进程。
`e7://room/<id>/join` → 网页路由 `/room/:id/join` 自动走同一条路。浏览器里「加入组网」退化为显示命令。
沙箱/无 TUN 环境可用 `E7_SKIP_CAP=1` 跳过提权（仅供测试）。

## 还没进去的
- 成员列表的 ping / 直连-中继（需要解析 easytier-cli 输出）、Windows 的路由兜底、Headscale（P2）
- macOS：icon.icon 没生成
