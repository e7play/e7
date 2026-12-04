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

基础设施跑 Docker，编出来的 Stoat 服务直接在宿主机运行，前端用 nginx 从同一个源提供：

```bash
# 1. 编译后端（首次 10–25 分钟；跳过 fat LTO、限 5 并发以免吃光内存）
cd stoat && CARGO_HOME=../.cargo-home CARGO_PROFILE_RELEASE_LTO=false cargo build --locked --release -j 5

# 2. 构建前端
cd web && npx -y pnpm@11.3.0 install --frozen-lockfile
(cd packages/solid-livekit-components && pnpm build)
(cd packages/client && npx lingui compile --typescript && printf 'VITE_HOST=localhost:18080\nVITE_API_URL=http://localhost:18080/api\n' > .env && NODE_OPTIONS=--max-old-space-size=6144 npx vite build)

# 3. 配置 + 起基础设施（mongo / redis / rabbit / minio / livekit / caddy / web）
cd deploy && printf 'y\nn\nn\n' | ./generate_config.sh localhost
sed -i 's#https://localhost#http://localhost:18080#g; s#wss://localhost#ws://localhost:18080#g' Revolt.toml stoat.json
docker compose -f docker-compose.local.yml up -d

# 4. 起 8 个 Stoat 服务（读 ./Revolt.toml + secrets.env，数据库等地址已指向 127.0.0.1）
./run-local.sh          # 日志在 deploy/logs/，停止用 ./stop-local.sh
```

打开 http://localhost:18080 ，注册 / 登录即可。细节见 `deploy/run-local.sh` 顶部的注释。

## 构建（打包镜像）

见 [docs/PLAN.md §1.4 自编译构建链](docs/PLAN.md)。要点：

- 前端：pnpm 11（`packageManager` 锁死）→ `solid-livekit-components` 子模块先 `pnpm build` → `lingui compile --typescript` → `vite build` 需要 `NODE_OPTIONS=--max-old-space-size=6144`
- 品牌资源：已移除私有的 Stoat 品牌子模块，构建自动使用 `web/packages/client/scripts/assets_fallback`；我们的品牌放进 `web/packages/client/assets/` 即可逐文件覆盖
- 后端：Rust 1.92（`stoat/rust-toolchain.toml`），**尚未实测**，是 B0 Spike 第一件事

## 许可证提醒

Stoat 后端与前端均为 **AGPL-3.0**：我们对这些仓库的所有修改必须公开，并且不能使用 Stoat 的品牌 / 品牌资产宣传本平台（需署名 "Powered by Stoat"）。