# 桌面端打包说明（Linux / Windows）

基于 for-desktop（Electron 44）的 e7 fork，`desktop/` 仓库 `e7` 分支。

## 产物（dist/）

| 文件 | 说明 |
|---|---|
| `e7-linux-x64-1.6.0.zip` | 解压后 `./e7` 直接运行 |
| `e7-win32-x64-1.6.0-portable.zip` | 解压后 `e7.exe` 直接运行（便携版，无安装器、无自动更新） |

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

## 还没进去的

- 组网 sidecar（EasyTier 运行时下载 / setcap / 起进程 / 心跳 / 路由兜底）——下一个里程碑
- macOS：icon.icon 没生成
