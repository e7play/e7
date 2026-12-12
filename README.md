# e7 · 游戏社区平台

基于 **Stoat**（原 Revolt，AGPL-3.0）自编译的游戏社区平台：Discord 式聊天 / 语音 + Mod 中心（Thunderstore 兼容）+ 异地组网开黑房间 + 桌面启动器。

规划见 [docs/PLAN.md](docs/PLAN.md)。

## 仓库布局

四个目录各自是**独立的 git 仓库**（不是 submodule），都 fork 自 `stoatchat/*`，远端 `upstream` 指向官方：

| 目录 | 上游 | 内容 | 我们的改动放哪 |
|---|---|---|---|
| `stoat/` | stoatchat/stoatchat | Rust 后端（delta / bonfire / autumn / january / pushd …） | `crates/services/e7/`（新增 crate） |
| `web/` | stoatchat/for-web | Solid.js 客户端 | `packages/client/src/interface/{mods,rooms}`、`packages/client/assets/`（品牌） |
| `desktop/` | stoatchat/for-desktop | Electron 壳 | `src/e7/` |
| `deploy/` | stoatchat/self-hosted | compose / Caddy / 配置模板 | 镜像指向我们自己的 |

## 分支策略

- `main`：**官方镜像**，只允许 fast-forward 到 `upstream/main`，绝不直接提交
- `e7`：我们的集成分支，所有改动在这里；每月 rebase 到 `main`

### 远端（2026-12-12 起）

| 远端 | 地址 | 用途 |
|---|---|---|
| `origin` | **自建 GitLab** `ssh://git@labgf/e7/<项目>.git`（`stoatchat` / `for-web` / `for-desktop` / `self-hosted` / `for-mobi` / 外层 `e7`） | 主远端，日常 push / MR。`labgf` 是 `~/.ssh/config` 里的别名（lab.gf:22222 + 专用密钥 `id_ed25519_labgf`），**用真主机名会拿错密钥** |
| `github` | `git@github.com:e7play/<同名>.git` | GitHub，CI（e7-images / e7-web / e7-desktop → ghcr → Dokploy webhook）还在那边跑；要出镜像就 `git push github e7` |
| `upstream` | `stoatchat/*` 官方 | 同步用 |

移动端：`android/`（Kotlin Multiplatform，含 `iosApp/`）→ `for-mobi`，见 [docs/mobile-build.md](docs/mobile-build.md)。

## 第一次：把 fork 建到 GitHub

本机没有 `gh`，先在网页上点 Fork（或装 `gh` 后用 `gh repo fork`）：

- https://github.com/stoatchat/stoatchat → 命名 `stoat`
- https://github.com/stoatchat/for-web → 命名 `web`
- https://github.com/stoatchat/for-desktop → 命名 `desktop`
- https://github.com/stoatchat/self-hosted → 命名 `deploy`

然后给四个本地仓库加 `origin` 并推送：

```bash
scripts/add-origins.sh <你的GitHub用户名或组织>        # 默认 ssh
scripts/add-origins.sh <owner> https                   # 用 https
```

## 同步上游

```bash
scripts/sync-upstreams.sh            # 拉取 upstream，main 快进到最新
scripts/sync-upstreams.sh --rebase   # 同上，并把每个仓库的 e7 rebase 到 main
```

rebase 冲突时脚本会停下，解决后在该仓库执行 `git rebase --continue`，再重跑脚本。

## 本地跑起来（不用先 fork）

已验证可行的最短路径（2026-12-04）：**宿主机编译 Rust，前端和 8 个服务都跑在 Docker 里**，全部走 http://localhost:18080 。

```bash
# 0. Rust 工具链：仓库钉死 1.92.0（rust-toolchain.toml），系统 Rust 版本太高会编不过
#    有 rustup 的话会自动切换；没有就：curl https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.92.0

# 1. 编译后端（约 15 分钟；关 LTO、限 5 并发，峰值约 4 GB 内存）
cd stoat && CARGO_PROFILE_RELEASE_LTO=false cargo build --locked --release -j 5

# 2. 构建前端
cd web && npx -y pnpm@11.3.0 install --frozen-lockfile
(cd packages/solid-livekit-components && pnpm build)
cd packages/client && npx lingui extract && npx lingui compile --typescript && node scripts/copyAssets.mjs   # extract 必须在 compile 前：上游提交的 .po 落后于源码，不 extract 会把消息 id 当文本显示
printf 'VITE_HOST=localhost:18080\nVITE_API_URL=http://localhost:18080/api\n' > .env
NODE_OPTIONS=--max-old-space-size=6144 npx vite build

# 3. 配置 + 基础设施（mongo / redis / rabbit / minio / livekit / caddy / web）
cd ../../deploy && printf 'y\nn\nn\n' | ./generate_config.sh localhost
sed -i 's#https://localhost#http://localhost:18080#g; s#wss://localhost#ws://localhost:18080#g' Revolt.toml stoat.json
docker compose -f docker-compose.local.yml up -d

# 4. 把编好的二进制打成镜像并启动 8 个 Stoat 服务
./build-local-images.sh && docker compose -f docker-compose.local.yml up -d

# 5. 冒烟测试：注册 → 建服 → 发消息 → 传文件 → 改头像
node smoke.mjs
```

打开 http://localhost:18080 注册即可。

### e7 环境变量（`deploy/e7.env`，api 容器读取）

| 变量 | 作用 |
|---|---|
| `E7_ADMINS` | 管理员的 user id，逗号分隔；只有他们能执行 `/node add / approve …` 和 `/runtime …` |
| `E7_SECRET_KEY` | 32 字节 base64，加密 Headscale api key / 网络密钥；不设则每次启动随机（本地开发可接受） |
| `E7_DEFAULT_REGION` | 新房间默认区域，默认 `cn` |
| `E7_GEO_URL` | `/node test` 的 IP 归属查询模板，默认 ip-api.com |
| `E7_BRAND_NAME` 等 | 可选。`/api/swagger/` 的品牌字段（`E7_BRAND_NAME` / `E7_BRAND_LOGO_URL` / `E7_APP_URL` / `E7_CONTACT_EMAIL` / `E7_TERMS_URL` / `E7_API_SERVER_URL` / `E7_DEVELOPER_DOCS_URL`），留空 = 默认 e7 或不下发，见 [docs/deployment.md §4.5](docs/deployment.md) |

改完 `docker compose -f docker-compose.local.yml up -d api`。管理员账号：先在网页注册，把 user id 写进 `E7_ADMINS`，然后加好友 `systembot`，私信里 `/node add easytier …`。停止：`docker compose -f docker-compose.local.yml down`（加 `-v` 清数据）。

文件说明：`deploy/docker-compose.local.yml`（本地全栈编排，基础设施端口只绑 127.0.0.1）、`deploy/Dockerfile.local` + `build-local-images.sh`（薄镜像打包）、`deploy/run-local.sh`（在宿主机直接跑二进制的替代方案，需要 `REDIS_URI`）。

服务端配置逐项说明、生产部署（域名 / TLS / 防火墙）、首次上线检查单（管理员 + 节点 + 运行时）、备份 / 升级 / 故障排查见 [docs/deployment.md](docs/deployment.md)。

## 构建（打包镜像）

见 [docs/PLAN.md §1.4 自编译构建链](docs/PLAN.md)。要点：

- 前端：pnpm 11（`packageManager` 锁死）→ `solid-livekit-components` 子模块先 `pnpm build` → `lingui compile --typescript` → `vite build` 需要 `NODE_OPTIONS=--max-old-space-size=6144`
- 品牌资源：已移除私有的 Stoat 品牌子模块，构建自动使用 `web/packages/client/scripts/assets_fallback`；我们的品牌放进 `web/packages/client/assets/` 即可逐文件覆盖
- 后端：Rust 1.92（`stoat/rust-toolchain.toml`），**尚未实测**，是 B0 Spike 第一件事

## 源码、署名与许可证

本平台是 **Stoat**（原 Revolt）的自编译 fork，Stoat 后端与前端均为 **AGPL-3.0**。按 AGPL §13 / 上游 FAQ 的要求：

- **对应源码公开**（五个仓库，均在 GitHub 上公开）：
  - 本仓库（文档 / 脚本）：<https://github.com/e7play/e7>
  - 后端 fork：<https://github.com/e7play/stoatchat>（改动在 `e7` 分支：`crates/services/e7`、`crates/services/rooms`）
  - 前端 fork：<https://github.com/e7play/for-web>
  - 桌面端 fork：<https://github.com/e7play/for-desktop>
  - 部署 fork：<https://github.com/e7play/self-hosted>
- **署名**：产品内所有 About / 设置页 / 托盘菜单显示 "Powered by Stoat · AGPL-3.0"；桌面端 Source Code 链接由 CI 烧成 `https://github.com/e7play/for-desktop/tree/<构建 commit>`（`E7_SOURCE_URL`）。
- **第三方声明**：e7 是第三方实例 / 第三方构建，与 Stoat 团队及 Revolt Platforms Ltd. 无关；不使用 Stoat 的品牌或品牌资产宣传本平台。
- **每项改动都要保留上游 LICENSE 与版权声明**；上游文件里的改动尽量只加一行 hook 并注明 `e7`。清单与状态见 [docs/decoupling.md](docs/decoupling.md)。