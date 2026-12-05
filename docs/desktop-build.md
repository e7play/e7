# 桌面端打包说明（Linux / Windows）

基于 for-desktop（Electron 44）的 e7 fork，`desktop/` 仓库 `e7` 分支。

## 产物（dist/）

| 文件 | 说明 |
|---|---|
| `e7-linux-x64-1.7.0.zip` | 解压后 `./e7` 直接运行 |
| `e7-win32-x64-1.7.0-portable.zip` | 解压后 `e7.exe` 直接运行（便携版，无安装器、无自动更新） |

两个包都**默认连接 `http://localhost:18080`**（本地实例）。指向别的实例：设置环境变量 `E7_WEB_URL=https://你的域名` 再启动（启动器读运行时环境变量，不用重新打包）。

## 和上游的差异（desktop 仓库 e7 分支）

- 品牌：名称 / 可执行名 / 协议名都是 `e7`，图标是脚本生成的占位图标（`assets/desktop/`，去掉了指向 Stoat 品牌资产的子模块）
- 深链：`e7://room/<id>/join` → 网页路由 `/room/<id>/join`
- 加载地址：`E7_WEB_URL`
- Discord RPC 仍指向 stoat.chat（待清理）

## 怎么打

```bash
cd desktop
export ELECTRON_MIRROR=https://npmmirror.com/mirrors/electron/
npx -y pnpm@11.3.0 install --frozen-lockfile
npx electron-forge make --targets=zip                  # Linux zip（本机没有 dpkg，不出 deb）
npx electron-forge package --platform=win32 --arch=x64 # Windows 便携目录 → 手动 zip
```

## Windows 安装包与签名

- Squirrel 安装包（`maker-squirrel`）**只能在 Windows 上打**：GitHub Actions `windows-latest`（配置已有，改 iconUrl 即可）
- 代码签名：Windows EV/OV 证书，否则 SmartScreen 拦；macOS 需 Developer ID + 公证
- 自动更新：squirrel + GitHub Releases；便携版没有

## 组网 sidecar（1.7.0 起）

「加入组网」→ 桌面端主进程：拉 `/e7/runtime/manifest` → 下载 EasyTier（sha256 校验）→ 解压到 `~/.e7/runtime/easytier/<版本>/` → Linux 首次 `pkexec setcap cap_net_admin,cap_net_raw+eip`（每版本一次，会弹认证）→ 起 `easytier-core` → 状态经 IPC 回传页面（每 30 秒心跳到 `/rooms/:id/members/@me/heartbeat`）→ 每 30 秒检查该 TUN 接口上是否出现房间 /24 之外的路由，有则杀掉（防跨境）。离开 / 退出应用时结束进程。
`e7://room/<id>/join` → 网页路由 `/room/:id/join` 自动走同一条路。浏览器里「加入组网」退化为显示命令。
沙箱/无 TUN 环境可用 `E7_SKIP_CAP=1` 跳过提权（仅供测试）。

## 还没进去的
- 成员列表的 ping / 直连-中继（需要解析 easytier-cli 输出）、Windows 的路由兜底、Headscale（P2）
- macOS：icon.icon 没生成
