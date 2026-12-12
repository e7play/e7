# 部署与运维指南（服务端配置 / 生产上线 / 日常运维）

本文覆盖 e7 整套服务端的**组件、构建产物、每个配置文件、本地与生产部署步骤、首次上线检查单、运维与故障排查**。构建链背景见 [PLAN.md §1.4](PLAN.md)，桌面端打包见 [desktop-build.md](desktop-build.md)，组网架构见 [networking-design.md](networking-design.md) / [rooms-design.md](rooms-design.md)。

> 文中命令除非特别标注，均已在 2026-12-06 的本地栈（`http://localhost:18080`）上执行过，或逐字来自仓库内的脚本 / README（会注明出处）。凡标注「未实测」的请先在测试环境验证。

---

## 1. 组件与端口总览

### 1.1 容器（`deploy/docker-compose.local.yml`，本地全栈）

| compose 服务 | 镜像 | 作用 | 容器内端口 | 宿主机端口（本地） |
|---|---|---|---|---|
| `api` | `e7/api:local`（二进制 `revolt-delta`） | REST API；**e7 crate 就编在这里**（`/bots/:id/commands`、`/channels/:id/interactions`、`/channels/:id/mesh*`、`/e7/nodes`、`/e7/runtime/manifest`），`systembot`、节点健康探测循环也在这个进程 | 14702 | 经 caddy `/api` |
| `events` | `e7/events:local`（`revolt-bonfire`） | WebSocket 网关，事件扇出 | 14703 | 经 caddy `/ws` |
| `autumn` | `e7/file-server:local`（`revolt-autumn`） | 文件上传 / 附件，S3 协议写 minio | 14704 | 经 caddy `/autumn` |
| `january` | `e7/proxy:local`（`revolt-january`） | 元数据 / 图片代理 | 14705 | 经 caddy `/january` |
| `gifbox` | `e7/gifbox:local`（`revolt-gifbox`） | GIF 搜索代理 | 14706 | 经 caddy `/gifbox` |
| `crond` | `e7/crond:local`（`revolt-crond`） | 定时任务 | — | 无 |
| `pushd` | `e7/pushd:local`（`revolt-pushd`） | Web Push 推送（VAPID） | — | 无 |
| `voice-ingress` | `e7/voice-ingress:local`（`revolt-voice-ingress`） | 接 LiveKit webhook | 8500 | 经 caddy `/ingress` |
| `database` | `docker.io/mongo:8` | MongoDB，Stoat 与 e7 的全部数据（库名 `revolt`） | 27017 | `127.0.0.1:27017` |
| `redis` | `valkey/valkey:9-alpine` | 缓存 / presence / pubsub | 6379 | `127.0.0.1:6379` |
| `rabbit` | `docker.io/rabbitmq:4` | 内部消息队列（API → bonfire） | 5672 | `127.0.0.1:5672` |
| `minio` | `docker.io/pgsty/silo`（MinIO 兼容） | 对象存储，bucket `revolt-uploads` | 9000 | `127.0.0.1:19000`（9000 被占） |
| `livekit` | `ghcr.io/stoatchat/livekit-server:v1.9.14` | 语音 SFU | 7880（HTTP/WS）、7881（TCP）、50000-50100/udp | `127.0.0.1:7880`、`127.0.0.1:7881`、`0.0.0.0:50000-50100/udp` |
| `headscale`（可选） | `docker.io/headscale/headscale:0.29.8` | 自建 Tailscale 控制面，第二种组网后端（§8）；sqlite + 内置 DERP/STUN | 8080、3478/udp | `127.0.0.1:18081`、`127.0.0.1:3478/udp` |
| `caddy` | `docker.io/caddy` | 反向代理 + 静态文件（`Caddyfile.local`、`stoat.json`、`assets/`、`runtime/`） | 80 | `127.0.0.1:18080` |
| `web` | `nginx:1.27-alpine` | 托管 `../web/packages/client/dist`（bind mount，只读） | 5000 | 仅 caddy 内部访问 |
| `createbuckets` | `docker.io/pgsty/mc` | 一次性：等 minio 就绪并建 bucket | — | 无 |

**本地唯一入口是 `http://localhost:18080`**；基础设施端口全部只绑 `127.0.0.1`（已验证：`ss -ltnp` 只看到 127.0.0.1 上的 18080/19000/27017/5672/6379/7880/7881），对外只多了一个 LiveKit 的 UDP 段 50000-50100。

`deploy/compose.yml` 是**上游 self-hosted 的生产编排**（官方镜像 `ghcr.io/stoatchat/*:v0.16.5`，caddy 直接占 80/443，livekit 直接占 7881 + UDP 段，基础设施不发布端口），e7 只往里加了可选的 `headscale` 服务（发布 `3478:3478/udp`，HTTP 由 Caddy 反代，§8）。e7 自己的生产 compose 还没落仓库，见 §5.2。

### 1.2 客户端

- **Web 客户端**：Solid.js，`web/packages/client` 构建成纯静态文件，由 `web` 容器（nginx）托管；通过 `/.well-known/stoat`（`stoat.json`）发现 API 地址。
- **桌面客户端**：Electron 44，`desktop/`；加载地址由环境变量 `E7_WEB_URL` 决定，默认 `http://localhost:18080`（`desktop/src/native/window.ts:27`）。组网 sidecar（EasyTier）按 `/e7/runtime/manifest` 下载运行时。

### 1.3 组网（mesh）相关

- **EasyTier 中继节点**：登记在 Mongo `revolt.e7_providers`（官方节点 / 社区节点），由 `@systembot` 的 `/node …` 管理；节点进程 `easytier-core` 跑在节点运营者自己的服务器上。
- **运行时清单**：`revolt.e7_runtimes`（`/runtime set` 写入），桌面端通过 `GET /api/e7/runtime/manifest?platform=<p>` 读取；安装包放在 `deploy/runtime/`，由 caddy 在 `/runtime/` 路径下提供（仅 `Caddyfile.local` 有这条路由）。
- e7 自己的集合（与 Stoat 同库，见 `stoat/crates/services/e7/src/store.rs`）：`e7_providers`、`e7_networks`、`e7_meshes`、`e7_mesh_members`、`e7_runtimes`、`e7_runtimes_history`。

---

## 2. 环境要求

| 项 | 要求 | 依据 |
|---|---|---|
| 操作系统（服务端） | Linux；上游推荐 Ubuntu Server（`deploy/README.md`），本机开发用的是 Arch | — |
| Docker | Docker Engine + compose 插件 + buildx；本栈用 `docker compose -f docker-compose.local.yml` | deploy/README 安装命令 |
| Rust（构建后端） | **1.92.0**，由 `stoat/rust-toolchain.toml` 钉死；有 rustup 会自动切换，系统自带的更高版本（本机 1.100）编不过它依赖的旧 redis-rs fork | README 步骤 0、PLAN §1.4 |
| Node / pnpm（构建前端与桌面） | Node 22+（实测 26.14.0）；pnpm **11.3.0**（`packageManager` 锁死，低版本拒绝安装），用 `npx -y pnpm@11.3.0` 调用 | README 步骤 2 |
| 内存 | 只跑栈：上游建议 ≥ 2 vCPU / 2 GB。**在同一台机器上编译**：后端关 LTO `-j 5` 峰值约 4 GB；`vite build` 需要 `--max-old-space-size=6144`，建议 ≥ 8 GB | README 步骤 1、PLAN §1.4 |
| 磁盘 | 实测：`stoat/target` **16 GB**、`.cargo-home` 1.3 GB、`web/node_modules` 942 MB、`desktop/node_modules` 349 MB、`dist/` 桌面包 638 MB；每个 `e7/*:local` 镜像 660–720 MB（8 个 ≈ 5.4 GB），基础镜像 mongo 1.17 GB + rabbitmq 451 MB + silo 238 MB。构建机预留 **≥ 40 GB**，纯运行的服务器 ≥ 20 GB（含数据增长） | 本机 `du` / `docker images` |
| 客户端 | Windows 10+（组网需要管理员权限创建 TUN）、Linux（首次 `pkexec setcap` 提权）；macOS 未生成图标，见 desktop-build.md | desktop-build.md |

---

## 3. 构建产物

三条链相互独立，可以分别重做；**升级时的重建顺序：后端镜像 → web → desktop**（见 §6.3）。§3.1–§3.3 是在本机出产物；后端与 web 的镜像也可以**完全由 GitHub Actions 构建并推到 GHCR**（§3.4，生产推荐——服务器上只拉镜像，不编译）。

### 3.1 后端：二进制 → `e7/*:local` 镜像

```bash
# 1) 编译全部 8 个服务（约 15 分钟；关 LTO、限 5 并发，峰值约 4 GB）   —— 根 README 步骤 1
cd stoat && CARGO_PROFILE_RELEASE_LTO=false cargo build --locked --release -j 5

# 1b) 只改了 e7 crate / delta 时，只编 api（离线、-j 6、codegen-units=16） —— deploy/build-api.sh 内容
export RUSTUP_HOME=<工作区>/.cargo-home/rustup CARGO_HOME=<工作区>/.cargo-home PATH=<工作区>/.cargo-home/bin:$PATH
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16
cd stoat && cargo build --offline --release -j 6 -p revolt-delta

# 2) 把 ../stoat/target/release/revolt-* 打成 e7/<服务>:local（8 个）   —— deploy/build-local-images.sh
cd ../deploy && ./build-local-images.sh

# 2b) 只重打 api 镜像（deploy-mesh.sh / commit-rebuild.sh 里的做法）
cd deploy && mkdir -p .image-context/bin && cp ../stoat/target/release/revolt-delta .image-context/bin/service \
  && docker build -q -f Dockerfile.local -t e7/api:local .image-context && rm -rf .image-context

# 3) 启动 / 重建容器
docker compose -f docker-compose.local.yml up -d            # 全部
docker compose -f docker-compose.local.yml up -d api        # 只重建 api
```

- 产物名 ↔ 服务名：`api:revolt-delta`、`events:revolt-bonfire`、`file-server:revolt-autumn`、`proxy:revolt-january`、`gifbox:revolt-gifbox`、`crond:revolt-crond`、`pushd:revolt-pushd`、`voice-ingress:revolt-voice-ingress`（`build-local-images.sh` 第 6 行）。脚本会检查每个二进制存在，缺一个就退出。
- `Dockerfile.local` 是**薄镜像**：`archlinux:base` + dav1d/openssl/gcc-libs/zlib/brotli/zstd/lcms2，把二进制拷成 `/usr/local/bin/service`，并固定 `ENV REDIS_URI=redis://redis`（`redis_kiss`/presence 自己读这个变量）。因为宿主编译的二进制动态链接 Arch glibc 2.44 / OpenSSL 4，所以基础镜像只能是 Arch；**生产用 `stoat/` 里的上游多阶段 Dockerfile（Debian / distroless，可复现）**——已接成 GitHub Actions，见 §3.4。
- `build-api.sh` 只编译、不打镜像；它把 `CARGO_HOME` 写死在 `/home/zhaishis/Projects/CODE/e7/.cargo-home`，换机器要改路径。
- 仓库脚本统一用 `export DOCKER_CONFIG=<工作区>/.docker-config`（`start-local.sh`、`deploy-mesh.sh`、`rebuild-web.sh`），避免写到只读的 `~/.docker`。

### 3.2 Web 客户端

```bash
cd web && npx -y pnpm@11.3.0 install --frozen-lockfile        # 根 README 步骤 2
(cd packages/solid-livekit-components && pnpm build)          # 子模块必须先 tsup 构建
cd packages/client && npx lingui extract && npx lingui compile --typescript && node scripts/copyAssets.mjs
printf 'VITE_HOST=localhost:18080\nVITE_API_URL=http://localhost:18080/api\n' > .env   # 本地实例
NODE_OPTIONS=--max-old-space-size=6144 npx vite build

# 之后只改了 TS/TSX、没改字符串：一条命令重建并安全重挂载 web 容器  —— deploy/rebuild-web.sh
cd ../../deploy && ./rebuild-web.sh
```

- **lingui 顺序**：`extract` 必须在 `compile` 前——上游提交的 `.po` 落后于源码，不 extract 会把消息 id 当文本显示（README）。compile 必须带 `--typescript`，默认 CJS 输出让 Rollup 报 `"messages" is not exported`（PLAN §1.4）。
- `rebuild-web.sh` 只跑 `tsc --noEmit` + `vite build`，**不跑 lingui**；改了任何 `<Trans>` / `t()` 字符串都要先手动跑上一段的 lingui 两步。
- 产物 `web/packages/client/dist`（实测 64 MB）由 `web` 容器 bind mount；`vite build` 会先 `rm -rf dist`，目录 inode 变了容器就会 404，所以脚本先 `stop web` 再 `up -d web`。
- 国内网络：`npm_config_cache` / `npm_config_store_dir` 指到工作区（脚本里已设），否则 npm 缓存指向只读路径会 EROFS（PLAN §1.4）。
- 生产构建把 `.env` 改成 `VITE_HOST=你的域名` / `VITE_API_URL=https://你的域名/api`（`generate_config.sh` 生成的 `.env.web` 就是这两个变量加 `VITE_DEV_GIFBOX_URL`）。这只是本机 nginx 镜像（`deploy/Dockerfile.web`，URL 构建时写死）的做法；CI 的 web 镜像把 URL 留到容器启动时注入，不用改 `.env`（§3.4）。

### 3.3 桌面客户端

见 [desktop-build.md](desktop-build.md)「怎么打」：`cd desktop && export ELECTRON_MIRROR=https://npmmirror.com/mirrors/electron/ && npx -y pnpm@11.3.0 install --frozen-lockfile`，然后 `npx electron-forge make --targets=zip`（Linux）和 `npx electron-forge package --platform=win32 --arch=x64`（Windows 便携目录，再手动 zip）。产物放 `dist/`：`e7-linux-x64-1.7.0.zip`、`e7-win32-x64-1.7.0-portable.zip`。两个包都默认连 `http://localhost:18080`，指向别的实例用 `E7_WEB_URL=https://你的域名` 启动，不用重新打包。

也可以完全交给 GitHub Actions（`desktop/.github/workflows/e7-desktop.yaml`：Windows 出 Squirrel 安装包 `e7-setup.exe` + 便携版，Linux 出 zip；实例地址从仓库变量 `E7_WEB_URL` **烘进包里**作为默认值；推 tag 自动建 GitHub Release，作为 Squirrel 自动更新的源）：见 [desktop-build.md](desktop-build.md)「用 GitHub Actions 出包」。

### 3.4 用 GitHub Actions 出镜像（生产推荐：服务器上不编译）

两个 fork 各有一个我们自己的 workflow，触发条件相同：**push 到 `e7` 分支**、**推 `e7-v*` tag**、**手动触发**（Actions 页面 → Run workflow）。产物推到 GHCR，命名空间用 `github.repository_owner` 自动取（当前组织 → `ghcr.io/e7play/e7/…`，换组织不用改文件）。

| 仓库（fork 名）→ workflow | 做什么 | 产物 |
|---|---|---|
| `e7play/stoatchat` → `.github/workflows/e7-images.yaml` | job **base**：根 `Dockerfile`（rust 1.92 多阶段：先编全部依赖，再编 8 个服务；依赖层用 GHCR registry cache `e7/base:buildcache`，Cargo 文件没变就跳过约 1 小时的编译）。job **services**：8 个矩阵，各自 `crates/**/Dockerfile`（`ARG BASE_IMAGE` 指向本次的 `e7/base:<sha>`），distroless + 单个二进制 | `ghcr.io/e7play/e7/base:<sha>`（只给后一个 job 用，约十几 GB，不部署）；`ghcr.io/e7play/e7/{api,events,file-server,proxy,gifbox,crond,pushd,voice-ingress}` |
| `e7play/for-web` → `.github/workflows/e7-web.yaml` | `web/Dockerfile`（node 24 + pnpm 11.3；`vite build` 把 `VITE_*` 烧成 `__VITE_*__` 占位符；运行镜像 = node:24-alpine + `docker/inject.js` + sirv，端口 5000）。checkout 必须带子模块 `packages/solid-livekit-components`（workflow 已设 `submodules: recursive`） | `ghcr.io/e7play/e7/web` |

- 每个镜像的 tag：**完整 commit sha**（每次构建都有）、`latest`（分支 push）、`e7-vX.Y.Z`（tag 名）。
- 镜像名 ↔ compose 服务名：`api=delta`、`events=bonfire`、`file-server=autumn`、`proxy=january`、`gifbox`、`crond`、`pushd`、`voice-ingress`（与 §3.1 一致）。
- 本机验证过：`web/Dockerfile` 原样可构建（354 MB，本机约 3 分钟），`inject.js` 用 compose 传的变量把 7 个占位符全部替换；`stoat` 的 9 个 Dockerfile 通过 `docker buildx build --call check`，根 Dockerfile 的依赖层在加上 `crates/services/{e7,rooms}` 两个成员后可解析（`cargo build --locked`）。

**GitHub 上要做的一次性设置**

1. **启用 Actions**：fork 默认关闭。打开 <https://github.com/e7play/stoatchat/actions> 与 <https://github.com/e7play/for-web/actions>，点 "I understand my workflows, go ahead and enable them"。之后推 `e7` 分支（或 tag）就会自动构建。
2. **上游自带的 workflows 已从 e7 分支删除**（2026-12-08，见 [decoupling.md](decoupling.md) §7）：stoat 只剩 `e7-images.yaml` + `rust.yaml`，for-web 只剩 `build-and-test.yml` + `e7-web.yaml`，for-desktop 只剩 `e7-desktop.yaml`，self-hosted 的两个 org 工具已删。删除前如果在 Actions 页面启用过它们，页面上可能还留着历史记录，无需处理。唯一例外：`stoat/.github/workflows/rust.yaml`（上游 lint/test）要 self-hosted runner `arc-runner-set`，我们没有——它在 Actions 页面会排队到超时，建议 Disable（或以后改成 `ubuntu-latest` 自用）。
3. **GHCR package 可见性**：新建的 package 默认 **私有**。二选一：
   - 公开：GitHub 头像 → Your packages → `e7/base` / `e7/api` … 每个 package → *Package settings* → *Danger Zone* → *Change visibility* → Public（源码本来就公开，推荐；`e7/base` 只是构建产物，公开也无妨）；
   - 或保持私有，在服务器上 `docker login ghcr.io`（用户名 = GitHub 用户名，密码 = 只勾 `read:packages` 的 classic PAT）。
4. **可选**：仓库 Settings → Secrets and variables → Actions → **Variables** 加 `CARGO_BUILD_JOBS`（默认 2）。GitHub 托管 runner 只有 2–4 vCPU / 7–16 GB 内存，而 base 镜像要对 8 个二进制做 fat-LTO 链接（很吃内存）：这个值限制同时跑的 rustc / 链接数。base job 若仍被 OOM kill（私有仓库的 7 GB runner 可能连 delta 一个链接都放不下），把 workflow 里 base job 的 `runs-on` 换成更大的 runner。首次 base 构建估计 1–3 小时（取决于 runner 规模，未在 GitHub 上实测；本机 32 核关 LTO 时全量 4 分钟），之后命中缓存只需重编 workspace 本身；8 个服务镜像和 web 各几分钟。

**服务器 / Dokploy 怎么用**：`deploy/.env.production.example` 默认已经是 CI 镜像——

```bash
E7_IMAGE_PREFIX=ghcr.io/e7play/e7           # 8 个后端：${E7_IMAGE_PREFIX}/<svc>:${E7_IMAGE_TAG}
E7_IMAGE_TAG=latest                         # 或填某个完整 sha 固定版本（推荐，升级 / 回滚只改这一行）
E7_WEB_IMAGE=ghcr.io/e7play/e7/web:latest   # 同样可以 :<sha>
# E7_GIFBOX_API_KEY=                        # 可选：Gifbox API key，启动时注入 web 容器
```

web 容器启动时，compose 用 `STOAT_DOMAIN` 生成 `VITE_HOST` / `VITE_API_URL` / `VITE_DEV_WS_URL`（`wss://域名/ws`）/ `VITE_DEV_MEDIA_URL`（`/autumn`）/ `VITE_DEV_PROXY_URL`（`/january`）/ `VITE_DEV_GIFBOX_URL`（`/gifbox`）/`VITE_GIFBOX_API_KEY` 交给 `inject.js` 替换占位符（两个 compose 文件的 `web.environment`），所以**同一个 web 镜像换域名只改 `STOAT_DOMAIN`**。这些变量对本机的 nginx 镜像（`deploy/Dockerfile.web`，URL 构建时写死）无效、留着无害。升级 = 改 `E7_IMAGE_TAG` / `E7_WEB_IMAGE` 为新 sha → `./prod.sh pull && ./prod.sh up -d`（Dokploy：改 Environment 后 Redeploy；用 `latest` 时需先在 compose 目录 `docker compose pull`，否则不会重新拉取）。不要在用 CI 镜像时跑 `./prod.sh build`——它会把本地构建的 nginx 镜像打成同一个 tag。

没有 GitHub 时的替代：§3.1 的 `e7/*:local` + §3.2 的 dist + `./prod.sh build web`，再 `./push-images.sh ghcr.io/e7play/e7 <tag>` 推上去（web 推的是 nginx 版，URL 已写死）。

---

## 4. 配置项逐个说明

所有文件都在 `deploy/`。除 `e7.env` 外，`Revolt.toml` `livekit.yml` `stoat.json` `secrets.env` `.env` `.env.web` `compose.override.yml` 都在 `deploy/.gitignore` 里，**不会进仓库**，生产环境请自己备份。

### 4.1 `Revolt.toml`（8 个服务共用的主配置，bind mount 到容器 `/Revolt.toml`）

由 `generate_config.sh` 生成；本地版内容（当前文件）：

```toml
[hosts]
app = "http://localhost:18080"            ; 对外访问地址（网页）
api = "http://localhost:18080/api"
events = "ws://localhost:18080/ws"        ; 本地是 ws://，生产是 wss://域名/ws
autumn = "http://localhost:18080/autumn"
january = "http://localhost:18080/january"
gifbox = "http://localhost:18080/gifbox"

[features]
assets = "http://localhost:18080/stoat-assets"   ; caddy 从 /srv/assets 提供

[hosts.livekit]
worldwide = "ws://localhost:18080/livekit"       ; 客户端连 LiveKit 的地址（经 caddy /livekit）

[api.livekit.nodes.worldwide]              ; 服务端连 LiveKit 的内网地址
url = "http://livekit:7880"
lat = 0.0
lon = 0.0
```

- 生成脚本默认写 `https://$DOMAIN` / `wss://$DOMAIN`，本地再用 `sed` 改成 `http://localhost:18080` / `ws://localhost:18080`（README 步骤 3）。
- 回答「启用摄像头/屏幕共享」为 Y 时会追加 `[features.limits.new_user]` 与 `[features.limits.default]` 的 `video_resolution = [1920, 1080]`、`video_aspect_ratio = [0.3, 10]`；视频分辨率超过上限会被踢出语音（deploy/README「Getting kicked…」）。
- 其他可选段（邮箱验证、验证码、自定义 S3、APNs/FCM 等）见上游 `crates/core/config/Revolt.toml`；手动加的段会在下次 `generate_config.sh --overwrite` 时被覆盖（旧文件改名 `.old`，需手工拷回）。
- **改端口 / 域名时必须同步**：`Revolt.toml` 的 `[hosts]` + `[hosts.livekit]`、`stoat.json`、`.env.web`、caddy 的端口映射（PLAN §1.4）。

**SMTP（邮件）**：`generate_config.sh` 不生成邮件配置。`[api.smtp]` 的 `host` 为空时：注册不验证邮箱、无法找回密码。生产必须配置，例如 Resend（lettre 0.10 只会 STARTTLS，用 587 + `use_starttls`，**不要用 465**）：
```toml
[api.smtp]
host = "smtp.resend.com"
username = "resend"
password = ""                 # 放 secrets.env：REVOLT__API__SMTP__PASSWORD='re_…'
from_address = "e7 <e7@e7.gg>"
port = 587
use_starttls = true

[api.smtp.expiry]
expire_verification = 604800
expire_password_reset = 3600
expire_account_deletion = 86400
```
配好后新用户需点邮件里的验证链接才能登录（`deploy/make-config-bundle.sh` 打包时会一起带上）。

### 4.2 `stoat.json`（客户端发现文件）

单行 JSON：`{"api":"http://localhost:18080/api"}`。caddy 在 `/.well-known/stoat` 路由里把它作为文件返回并带 `Access-Control-Allow-Origin *`，网页据此找 API。

### 4.3 Caddyfile：`Caddyfile`（生产）vs `Caddyfile.local`（本地）

两份文件路由相同，都是 `{$HOSTNAME} { … }` 一个站点块：

| 路径 | 转发到 | 备注 |
|---|---|---|
| `/.well-known/stoat` | 文件 `/stoat.json` | 客户端发现 |
| `/api*` | `http://api:14702` | 去前缀，`Location` 头改写回 `/api/` |
| `/ws` | `http://events:14703` | WebSocket |
| `/autumn*` | `http://autumn:14704` | 上传 |
| `/january*` | `http://january:14705` | 代理 |
| `/gifbox*` | `http://gifbox:14706` | |
| `/livekit*` | `http://livekit:7880` | 语音信令 |
| `/ingress*` | `http://voice-ingress:8500` | LiveKit webhook 回调 |
| `/stoat-assets*` | 文件 `/srv/assets`（`deploy/assets/` 子模块） | `Cache-Control no-cache` |
| `/runtime*`（**仅 local**） | 文件 `/srv/runtime`（`deploy/runtime/`） | 缓存 1 天；生产要提供运行时下载需加这条 |
| 其余 | `http://web:5000` | 网页 |

- **`Caddyfile.local`**：compose 里给 caddy 设 `HOSTNAME=:80`，端口映射 `127.0.0.1:18080:80`，所以是纯 HTTP、无 TLS，只监听本机。
- **`Caddyfile`（生产）**：`compose.yml` 用 `env_file: .env.web` 注入 `HOSTNAME=https://你的域名`（`generate_config.sh` 写入），caddy 占 80/443，**自动申请并续期 Let's Encrypt 证书**（证书在 `data/caddy-data`）。前提：域名 A/AAAA 记录指向服务器、80/443 对公网开放。
- **`compose.override.yml`**：`generate_config.sh` 问「放在另一个反向代理后面？」答 y 时生成，把 caddy 改成只监听 `8880:80`，由外层 nginx 做 TLS（上游 `Guides.md`）。
- LiveKit 的 7881/tcp 与 50000-50100/udp **不走 caddy**，由 livekit 容器直接发布（deploy/README「Why ports 7881 … aren't in the Caddyfile」）。

### 4.4 `livekit.yml`（bind mount 到 `/etc/livekit.yml`）

`generate_config.sh` 生成：`rtc.use_external_ip: true`（公网部署必需，节点能被 NAT 后的客户端直连）、`port_range_start/end: 50000/50100`、`tcp_port: 7881`；`redis.address: redis:6379`；`turn.enabled: false`（需要内嵌 TURN 时改 true）；`keys: <KEY>: <SECRET>`（与 `secrets.env` 里 LiveKit 的 key/secret 一致）；`webhook.api_key` + `urls: http://voice-ingress:8500/worldwide`。本地 `livekit.yml` 也是 `use_external_ip: true`；本地语音尚未实测（PLAN 里 B0 Spike 的待办项）。

### 4.5 `e7.env`（只有 `api` 容器读，`env_file` 第二项）

| 变量 | 作用 / 默认 | 代码位置 |
|---|---|---|
| `E7_ADMINS` | 实例管理员 user id，逗号分隔；只有他们能执行 `/node add / approve / reject / disable / enable / update / retire / default` 和 `/runtime set / min / rollback`（`/node offer / list / show / test`、`/runtime list` 任何人可用） | `e7/src/commands.rs::is_admin`、`admin.rs::requires_admin` |
| `E7_SECRET_KEY` | 32 字节密钥，**base64 或 64 位 hex**，AES-256-GCM 加密 Headscale api key / 节点网络密钥。不设或格式不对 → 每次启动随机密钥并打 warning，**重启后已存的密文全部解不开**（生产必须固定） | `e7/src/crypto.rs` |
| `E7_DEFAULT_REGION` | 新频道开组网时的默认区域，默认 `cn`；区域只能是 `cn` / `intl` | `e7/src/routes.rs:130`、`rooms/src/commands.rs::region` |
| `E7_GEO_URL` | `/node test` 查 IP 归属的模板，`{ip}` 占位；默认 `http://ip-api.com/json/{ip}?fields=status,country,regionName,city`。返回 JSON 需含 `country`（用于 `cn` 节点的防跨境校验） | `admin.rs::geo_for` |
| `E7_RUNTIME_URL_EXTRA` | `/runtime set` 额外允许的下载 URL 前缀，逗号分隔（内置白名单只有 EasyTier GitHub releases、pkgs.tailscale.com、tailscale.com）。自托管运行时（`http://localhost:18080/runtime/`）或 GitHub 代理必须加在这里；启动器仍校验官方 sha256 | `rooms/src/model.rs::runtime_url_allowed` |
| `E7_RESERVED_NAMES_SUBSTRING` / `_EXACT` | 可选。保留用户名/机器人名，逗号分隔；默认子串 `system, admin, administrator, 官方, e7管家`，精确 `e7, root, help, mod, moderator, support, staff, systembot, administrator, 官方, e7管家` | `e7/src/reserved.rs` |
| `E7_HEADSCALE_KEY_TTL_HOURS` | 可选。Headscale 成员 preauth key 的有效小时数，默认 `1`；key 单次使用，过期后成员重新拉 bundle 即可 | `rooms/src/headscale.rs:94` |
| `E7_HEADSCALE_EPHEMERAL` | 可选。`1` / `true` 时 Headscale 节点为 ephemeral，离线 30 分钟后自动删除（代价：离线成员从控制面消失，列表里只剩我们库里的记录） | `rooms/src/headscale.rs:112` |
| `E7_ET_ROTATE_SECS` | 可选。EasyTier 频道定时换 secret 的间隔秒数，默认 `21600`（6 小时）；`0` 关闭。到期时若有人在在线，延到无人在线再换（健康循环每 5 分钟复查） | `e7/src/mesh.rs::housekeeping` |
| `E7_ET_ROTATE_MAX_SECS` | 可选。上面延期的上限秒数，默认 `86400`（24 小时）：到了即使有人在线也换（封顶泄露 secret 的可用时间） | `e7/src/mesh.rs::housekeeping` |
| `E7_DOH_URL` | 可选。`/node test` 解析 `txt://` `srv://` 发现地址用的 DNS-over-HTTPS 模板，含 `{name}` `{type}` 占位；默认 AliDNS `https://dns.alidns.com/resolve?name={name}&type={type}`。（`srv://` 记录固定映射为 tcp+udp，代码里没有对应的环境变量） | `rooms/src/easytier.rs:246` |
| `E7_BRAND_NAME` | 可选。`/api/swagger/` 公开 API 文档的标题 / 联系人名，默认 `E7 Play` | `delta/src/routes/mod.rs::custom_openapi_spec` |
| `E7_BRAND_LOGO_URL` / `E7_APP_URL` / `E7_CONTACT_EMAIL` / `E7_TERMS_URL` / `E7_DEVELOPER_DOCS_URL` | 可选。Swagger 的 x-logo / 联系人链接 / 邮箱 / 服务条款 / 外部开发文档；**留空 = 该字段不下发**（不再出现任何 stoat.chat 地址） | 同上 |
| `E7_API_SERVER_URL` | 可选。Swagger "try it out" 的服务器地址，默认 `/`（即本实例） | 同上 |

生成密钥（已执行，示例输出 `LPEjoDO1rX1xlDCp+jysv05OYUw+JnuKm5nMATv/2l0=`）：

```bash
openssl rand -base64 32        # 写入 e7.env: E7_SECRET_KEY=<输出>；也可用 openssl rand -hex 32
```

改完 `e7.env` 后必须重建 api 容器才生效：`docker compose -f docker-compose.local.yml up -d api`（env_file 在容器创建时读取）。当前本地文件：`E7_SECRET_KEY`、`E7_ADMINS=01M90YBCXDD6JT90XA0PMZ5RQV`、`E7_DEFAULT_REGION=cn`、`E7_RUNTIME_URL_EXTRA=http://localhost:18080/runtime/,https://gh-proxy.com/,https://ghfast.top/`。

**邮件（启用 `[api.smtp]` 之前必读）**：api 启动时把实例品牌（`/links` 的 brand / support / source / legal，见 §4.1 的 `[features.legal_links]`）交给数据库层的邮件模板，验证 / 重置密码 / 删号 / 封禁邮件全部走我们自己的 `stoat/crates/core/database/templates/e7/`（HTML + 纯文本，署名 "third-party instance powered by Stoat"，无公司落款），与 `Revolt.toml` 的 `production` 标志**无关**。即便如此也不要把 `production` 设为 `true`：它还会打开 Discover 接口和一个迁移，而且品牌没加载成功时会回落到上游模板——那时 `production=true` 发出的是 Stoat 公司署名的邮件。发件人（`from_address` / `reply_to`）必须用自己的域名。

### 4.6 `secrets.env`（5 个密钥，所有 Rust 服务 `env_file`）

由 `generate_config.sh` 从 `secrets.env.example` 复制并填充，格式 `NAME='value'`，权限 600：

| 变量 | 生成方式 | 丢失后果 |
|---|---|---|
| `REVOLT__PUSHD__VAPID__PRIVATE_KEY` / `_PUBLIC_KEY` | `openssl ecparam -name prime256v1` | 已订阅的 Web Push 全部失效 |
| `REVOLT__FILES__ENCRYPTION_KEY` | `openssl rand -base64 32` | **所有已上传文件永久无法解密** |
| `REVOLT__API__LIVEKIT__NODES__WORLDWIDE__KEY` / `_SECRET` | `openssl rand -hex 6` / `-hex 24` | 语音不可用，需同步改 `livekit.yml` |

- 脚本只在变量为空时生成新值；已有值则沿用。**生产环境必须重新生成一套**，不要沿用开发机的 `secrets.env`（它在本地栈里是公开可见的）。
- 2026-02-28 之前的实例把密钥写在 `Revolt.toml`，升级前要把它们拷进 `secrets.env`，否则 `generate_config.sh` 会覆盖（deploy/README「Notices」）。
- compose 里还写死了两对内部凭证，生产请改：`rabbit` 的 `RABBITMQ_DEFAULT_USER/PASS`（`rabbituser/rabbitpass`）、`minio` 的 `MINIO_ROOT_USER/PASSWORD`（`minioautumn`，`createbuckets` 的 `mc alias set` 也要同步改）。它们只在 compose 内网使用，本地没有发布到宿主机。

### 4.7 `generate_config.sh` 用法（上游脚本，未改动）

```bash
cd deploy
./generate_config.sh your.domain              # 首次生成；交互问 3 个问题
printf 'y\n' | ./generate_config.sh your.domain   # 1) 放在另一个反向代理后面？ y → caddy 只听 8880，.env 写 STOAT_DOMAIN=
                                             # 2) 启用摄像头/屏幕共享？ [Y/n]
                                             # 3) 自带 assets？ [y/N]，N 则 git submodule update --init assets
./generate_config.sh --overwrite your.domain  # 升级后重新生成（旧文件改名 *.old）
```

- 生成 / 改写：`secrets.env`（只补空缺）、`.env`（`STOAT_DOMAIN=<域名>`，caddy 容器用）、`.env.web`、`stoat.json`、`Revolt.toml`、`livekit.yml`、`compose.override.yml`（可选）。
- 已有 `Revolt.toml` 而不带 `--overwrite` → 拒绝运行；`--overwrite` 但没有 `secrets.env` → 也拒绝（防止丢密钥）。
- 本地开发的最短路径（README 步骤 3）：`printf 'y\nn\nn\n' | ./generate_config.sh localhost`，然后 `sed -i 's#https://localhost#http://localhost:18080#g; s#wss://localhost#ws://localhost:18080#g' Revolt.toml stoat.json`。注意 `generate_config.sh` 写的是 `https://localhost`，不改的话 API 会按 TLS 地址去连。

### 4.8 数据卷：什么在哪

| 路径 | 内容 | 备份 |
|---|---|---|
| `deploy/data/db/` | MongoDB 全部数据（属主 uid 999，`sudo` 才能读） | **必**（§6.2） |
| `deploy/data/minio/` | 对象存储（附件、头像、表情、Mod 包） | **必** |
| `deploy/data/rabbit/` | RabbitMQ 状态 | 可选 |
| `deploy/data/headscale/` | Headscale sqlite（`db.sqlite`）+ `noise_private.key` / `derp_server_private.key`（root 属主） | 必（私钥丢了所有节点要重新注册） |
| `deploy/data/caddy-data/`、`caddy-config/` | 生产 TLS 证书与 caddy 状态 | 可选（丢了会重新签） |
| `deploy/runtime/` | EasyTier 安装包（`easytier-{linux,windows}-x86_64-v2.6.4.zip`，共 56 MB），caddy 在 `/runtime/` 提供 | 必（或按 `e7_runtimes` 里的 url 重新下载） |
| `deploy/assets/` | 白标静态资源（`/stoat-assets`） | git 子模块 |
| `deploy/logs/` | `run-local.sh` 的进程日志与 `pids` | 否 |
| `web/packages/client/dist/` | 前端构建产物（web 容器 bind mount） | 可重建 |
| `deploy/.env`、`.env.web`、`Revolt.toml`、`stoat.json`、`livekit.yml`、`secrets.env`、`e7.env`、`Caddyfile*` | 配置 | **必**（都在 .gitignore 里） |

这些全是 **bind mount**，所以 `docker compose down -v` **不会**删掉它们；要彻底重置本地栈必须手动 `sudo rm -rf deploy/data/{db,minio,rabbit}`（不可恢复，先备份）。

---

### 4.9 `.env.production`（生产 compose 插值变量，`deploy/docker-compose.prod.yml`）

| 变量 | 默认 | 作用 |
|---|---|---|
| `STOAT_DOMAIN` | （必填） | 你的域名；compose 网络里把它别名到 caddy（Revolt.toml 的 `https://域名` 回调才能通），由 `generate_config.sh` 写入 |
| `E7_IMAGE_PREFIX` / `E7_IMAGE_TAG` | `ghcr.io/e7play/e7` / `latest` | 8 个后端镜像 `${E7_IMAGE_PREFIX}/<svc>:${E7_IMAGE_TAG}`；默认是 GitHub Actions 推到 GHCR 的镜像（§3.4），本机产物则填 `e7` / `local` |
| `E7_WEB_IMAGE` | `ghcr.io/e7play/e7/web:latest` | 前端镜像。CI 镜像（`web/Dockerfile`，启动时注入 URL）或本机 nginx 镜像 `e7/web:local`（`./prod.sh build web`，URL 构建时写死） |
| `E7_GIFBOX_API_KEY` | （空） | 可选，Gifbox API key → web 容器的 `VITE_GIFBOX_API_KEY`（只对 CI 的 web 镜像生效） |
| `VITE_EMOJI_CDN` | （空） | 可选，表情包自托管目录（如 `https://域名/emoji`）→ 客户端 `VITE_EMOJI_CDN`；留空则从 `static.stoat.chat` 加载（每个表情一次第三方请求，W15） |
| `VITE_GEO_URL` | （空） | 可选，年龄门 IP 归属查询（返回 `{"countryCode","isAgeRestrictedGeo"}`）→ `VITE_GEO_URL`；留空 = 不查询、不拦截，用户 IP 不发给任何第三方（W23） |
| `VITE_GIFBOX_SITE_URL` | （空） | 可选，自建 Gifbox 网页版地址 → `VITE_GIFBOX_SITE_URL`；留空 = 不显示 "Open in Gifbox / Report GIF / Upload" 链接（不再指向 gifbox.me） |
| `HTTP_PORT` / `HTTPS_PORT` | 80 / 443 | Caddy 对外端口（LiveKit UDP 段须与 livekit.yml 一致） |
| `LIVEKIT_TCP_PORT` / `LIVEKIT_UDP_RANGE` | 7881 / 50000-50100 | LiveKit 媒体端口 |
| `COMPOSE_PROFILES` | （空） | 设为 `headscale` 启用自建 Tailscale 控制面（§8） |
| `HEADSCALE_STUN_PORT` | 3478 | Headscale STUN UDP 端口 |

机密不在这里：`secrets.env`（所有 Rust 服务）、`e7.env`（api）、`.env.web`（caddy 的 HOSTNAME）。模板：`deploy/.env.production.example`。

## 5. 部署步骤

### 5.1 本地开发（已验证路径，根 README「本地跑起来」）

```bash
# 0. Rust 1.92.0（rustup 自动切换；否则 curl https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.92.0）
# 1. 后端
cd stoat && CARGO_PROFILE_RELEASE_LTO=false cargo build --locked --release -j 5
# 2. 前端
cd ../web && npx -y pnpm@11.3.0 install --frozen-lockfile
(cd packages/solid-livekit-components && pnpm build)
cd packages/client && npx lingui extract && npx lingui compile --typescript && node scripts/copyAssets.mjs
printf 'VITE_HOST=localhost:18080\nVITE_API_URL=http://localhost:18080/api\n' > .env
NODE_OPTIONS=--max-old-space-size=6144 npx vite build
# 3. 配置 + 基础设施
cd ../../deploy && printf 'y\nn\nn\n' | ./generate_config.sh localhost
sed -i 's#https://localhost#http://localhost:18080#g; s#wss://localhost#ws://localhost:18080#g' Revolt.toml stoat.json
printf 'E7_SECRET_KEY=%s\nE7_ADMINS=\nE7_DEFAULT_REGION=cn\nE7_RUNTIME_URL_EXTRA=http://localhost:18080/runtime/,https://gh-proxy.com/,https://ghfast.top/\n' "$(openssl rand -base64 32)" > e7.env   # README 没写这步；按当前 deploy/e7.env 的格式补的，openssl 部分已执行
docker compose -f docker-compose.local.yml up -d
# 4. 8 个 Stoat 服务
./build-local-images.sh && docker compose -f docker-compose.local.yml up -d
# 5. 冒烟：注册 → 建服 → 发消息 → 传文件 → 改头像
node smoke.mjs
```

打开 `http://localhost:18080` 注册。辅助脚本：

- `./start-local.sh`：重启机器后拉起栈（幂等），等 `/api/` 返回 200，打印容器状态、`web` / `api` 探活和已登记节点。
- `docker compose -f docker-compose.local.yml down`：停止（数据保留）。
- `./run-local.sh`：**替代方案**——8 个服务直接跑宿主机二进制（`../stoat/target/release/revolt-*`），基础设施仍用 compose；它把 Mongo/Redis/Rabbit/MinIO/LiveKit 都指到 `127.0.0.1`，并额外导出 `REDIS_URI=redis://127.0.0.1:6379`（`redis_kiss` 默认 `redis://localhost` 会先解析到 ::1，而 Docker 端口只有 IPv4）。日志在 `deploy/logs/<svc>.log`，停止用 `./stop-local.sh`。
- 更多冒烟脚本：`node smoke-systembot.mjs`（systembot 加好友、命令列表、保留名）、`node smoke-mesh.mjs`（开组网 → bundle → 心跳 → 关闭）。

### 5.2 生产（域名 + TLS）

**前置**：域名 A/AAAA 记录指向服务器；服务器开放 **80/443 tcp**（caddy，TLS 签发也要 80）、**7881 tcp**、**50000-50100/udp**（LiveKit RTC）。上游的 ufw 规则（deploy/README）：

```bash
ufw allow ssh && ufw allow http && ufw allow https && ufw allow 7881/tcp && ufw allow 50000:50100/udp
ufw default deny && ufw enable
```

**生产 compose 已就位：`deploy/docker-compose.prod.yml`**（项目名 `e7`，变量来自 `deploy/.env.production`）。它相对本地版的差异：Caddy 发布 80/443(+udp) 并用 `.env.web` 的 `HOSTNAME=https://域名` 自动 TLS；LiveKit 只发布 7881/tcp + UDP 段（信令走 Caddy `/livekit`）；web 用独立镜像 `deploy/Dockerfile.web`（nginx + 构建好的 dist，不挂源码目录）；数据库/Redis/Rabbit/MinIO 不发布端口；8 个服务镜像由 `${E7_IMAGE_PREFIX}/<svc>:${E7_IMAGE_TAG}` 决定；Headscale 作为可选 profile；Caddyfile 已含 `/runtime*` 路由并加载 `deploy/caddy/*.caddy` 片段。操作顺序：

```bash
cd deploy
cp .env.production.example .env.production      # 填 STOAT_DOMAIN（=你的域名）、镜像前缀/tag、端口；机密不要放这里
./generate_config.sh 你的域名                    # 生成 Revolt.toml / stoat.json / secrets.env / .env.web / livekit.yml
printf 'E7_SECRET_KEY=%s\nE7_ADMINS=\nE7_DEFAULT_REGION=cn\nE7_RUNTIME_URL_EXTRA=https://你的域名/runtime/,https://gh-proxy.com/,https://ghfast.top/\n' "$(openssl rand -base64 32)" > e7.env
# 可选：Headscale —— .env.production 里打开 COMPOSE_PROFILES=headscale，cp caddy/headscale.caddy.example caddy/headscale.caddy 并改域名
./prod.sh pull                                  # 拉 GHCR 上的 CI 镜像（私有 package 先 docker login ghcr.io，§3.4）
./prod.sh up                                    # 前台起一遍，确认没有 critical error，再 Ctrl+C
./prod.sh up -d && ./prod.sh ps                 # 常驻
```

- `./prod.sh` 就是 `docker compose --env-file .env.production -f docker-compose.prod.yml` 的封装：`build` / `up [-d]` / `down` / `ps` / `logs -f <svc>` / `restart <svc>`。
- 镜像默认来自 GitHub Actions（`ghcr.io/e7play/e7/*`，§3.4），服务器上不编译；私有 package 先 `docker login ghcr.io`。想固定版本就把 `E7_IMAGE_TAG` 改成某个完整 sha。
- 不用 CI 的替代：同一台机器上 `./build-local-images.sh` 产出 `e7/*:local`，web 按 §3.2 构建出 dist 后 `./prod.sh build web`（此时 `.env.production` 里改回 `E7_IMAGE_PREFIX=e7`、`E7_IMAGE_TAG=local`、`E7_WEB_IMAGE=e7/web:local`）。这是 Arch 薄镜像，生产不如 §3.4 的 Debian / distroless 镜像稳妥。
- 生成后检查 `Revolt.toml` 的 `[hosts]` 全是 `https://你的域名`、`events`/`livekit` 是 `wss://`；`secrets.env` 必须是新生成的（§4.6）；`/runtime*` 的 zip 放 `deploy/runtime/`。
- 注意：`generate_config.sh` 会重写 `deploy/.env`（只保留 `STOAT_DOMAIN`），所以生产变量统一放 `.env.production`（已被 .gitignore 忽略）。

**放在已有 nginx 后面**：`generate_config.sh` 第一问答 y（caddy 听 `8880`，`compose.override.yml`），nginx 里 `proxy_pass http://127.0.0.1:8880;` 并对 `/ws`、`/livekit` 加 `proxy_http_version 1.1; proxy_set_header Upgrade $http_upgrade; proxy_set_header Connection "upgrade";`，请求体上限按上传限制放宽（`client_max_body_size`）。LiveKit 的 7881 / UDP 段仍须直通，不经 nginx。

### 5.4 Dokploy 部署（Traefik 负责 TLS，Caddy 只做站内路由）

Dokploy 的 Compose 类型应用用 **Traefik 标签**配域名、把界面里填的变量写进 `code/.env`；**每次 Deploy 都会重建 `code/` 目录**（只保留它自己写的 docker-compose.yml 和 .env），所以配置与数据必须放在 `code/` 的上一级，compose 里所有挂载/ env_file 都以 `E7_DIR` 开头。用 `deploy/docker-compose.dokploy.yml`。

1. **镜像推到仓库**（本机构建好之后）或直接用 GitHub Actions 产物（§3.4）：
   ```bash
   cd deploy && docker login ghcr.io && ./push-images.sh ghcr.io/<你的组织>/e7 <tag>
   ```
2. **配置包**：`./generate_config.sh 你的域名`（HTTPS）→ 写 `e7.env`、`Revolt.toml` 的 `[api.smtp]`（§4.1）→ `.env.web` 改 `HOSTNAME=:80`（TLS 由 Traefik 终止）→ `./make-config-bundle.sh` 得到 `e7-config.tar.gz`。
3. **Dokploy**：Project → New → **Docker Compose**，粘贴 `docker-compose.dokploy.yml` 全文；Environment 里填：
   | 变量 | 值 |
   |---|---|
   | `STOAT_DOMAIN` | 你的域名（Traefik Host 规则 + 网络别名） |
   | `E7_DIR` | `/etc/dokploy/compose/<项目>/<应用>`（**code/ 的上一级**，配置和数据都放这里） |
   | `E7_IMAGE_PREFIX` / `E7_IMAGE_TAG` | `ghcr.io/<组织>/e7` / tag |
   | `E7_WEB_IMAGE` | `ghcr.io/<组织>/e7/web:<tag>` |
   | `LIVEKIT_TCP_PORT` / `LIVEKIT_UDP_RANGE` | 7881 / 50000-50100 |
   | `COMPOSE_PROFILES` | 需要 Headscale 时填 `headscale`（并把 `hs.<域名>` 解析到服务器） |
4. **上传配置**（SSH，Dokploy 的应用名目录下）：
   ```bash
   ssh -p <端口> root@服务器 'mkdir -p /etc/dokploy/compose/<项目>/<应用> && tar xzf - -C /etc/dokploy/compose/<项目>/<应用>' < deploy/e7-config.tar.gz
   ```
   **不要解到 `code/`**——下次 Redeploy 会被清掉。运行时文件（`secrets.env`、`e7.env`、`.env.web`）放这里，不要放进 Dokploy 的 Environment。
5. **防火墙**：放行 80/443（Traefik）、7881/tcp、50000-50100/udp（LiveKit 媒体）；Headscale 再加 3478/udp。
6. **域名**：DNS 指到服务器；Traefik 自动签发 Let's Encrypt（首次签发要几十秒）。
7. 之后按 §5.3 检查单走：注册管理员 → `E7_ADMINS`（改 `E7_DIR/e7.env` 后 Redeploy）→ 加好友 systembot → 登记节点/运行时。

数据在 `E7_DIR/data/`（mongo / rabbit / minio / caddy / headscale），备份见 §6.2；Dokploy 的"删除应用"会删掉整个目录，升级只 Redeploy。

### 5.3 首次上线检查单（管理员 + 组网）

1. **注册第一个用户**：网页 `https://你的域名` 注册（注册会拦一次性邮箱域名，`example.com` 直接 401——PLAN §1.4；本地测试用的是 `@163.com`）。
2. **拿到自己的 user id**（26 位 ULID，形如 `01M90YBCXDD6JT90XA0PMZ5RQV`）：浏览器开发者工具里看任意请求的响应，或
   `curl -s -H "x-session-token: <网页里的会话 token>" https://你的域名/api/users/@me` 取 `_id`。
3. **写进 `E7_ADMINS`**（`deploy/e7.env`，多个用逗号），然后 `docker compose -f docker-compose.local.yml up -d api`（生产换成你的 compose 文件名）。
4. **加好友 `systembot`**：好友搜索 `systembot`（或 `systembot#0001`），请求会被自动接受，私信里立刻收到「你好，我是 e7 管家…」。它只在私信里响应，服务器频道里发 `/` 不行（smoke-systembot.mjs 验证过 `outside_dm`）。
   - `@systembot` 住在**上游的系统账号**上（id `00000000000000000000000000`，上游 fe9dc288 引入；系统消息、平台私信、我们的管理命令同一个身份）。从 2026-12-11 之前的版本升级时：旧账号（`01K7E7E7…`）自动改名 `systembot-legacy`（旧聊天记录保留），它的好友会收到新账号的迁移私信——**管理员需要重新加一次 `systembot` 好友**；迁移通知只在首个 api 启动时跑一次（`e7_settings` 里的 `systembot_legacy_notified`）。
5. **登记官方 EasyTier 节点**——在 systembot 私信里输入 `/node`，`action` 选 `add`，`args` 填（**语法来自 `stoat/crates/services/rooms/src/commands.rs::parse_node`，是 `--flag` 形式，不是位置参数**）：
   ```
   easytier udp://<节点公网IP>:11010 [--pool 10.127.0.0/16] --name <节点名> --region cn
   ```
   `--region` 只接受 `cn` / `intl`；`--pool` 是该节点分配频道子网（/24）的池。回复里有节点 `ID`。
6. **跑起节点进程**：在节点服务器上以 root 运行 `easytier-core --network-name e7-node-<节点ID小写> --network-secret <secret> --peers udp://<本机>:11010`——network-secret 用 `/node` → `show` → `<ID>` 查看（返回完整 JSON，含 `mesh` 字段）。社区用户走的是 `/node offer udp://ip:11010 --name 名字 --region cn`（任何人都可用，最多 3 个），机器人会把这条命令直接回给他。
7. **测试并上线**：`/node` → `test` → `<ID>`（api 会从自己所在网络探测节点并查 IP 归属）；通过后 `/node` → `approve` → `<ID>`；`/node` → `default` → `<ID>` 设为区域默认节点。api 容器探测不到（比如节点只对公网开放）时 `test <ID> -f` 记录为已测试，再 `approve <ID> -f` 强制上线；`cn` 节点 IP 归属显示非中国会被拒，确认误判才加 `-f`。
8. **登记运行时（桌面端要下载的 EasyTier）**：先算校验值、把 zip 放进 `deploy/runtime/`：
   ```bash
   sha256sum deploy/runtime/easytier-windows-x86_64-v2.6.4.zip      # 已执行：27af91e270e554709b048bd32327fefd2dfce5062ae1e8701af7550c6f525f84
   stat -c %s deploy/runtime/easytier-windows-x86_64-v2.6.4.zip      # 32657720
   curl -sI http://localhost:18080/runtime/easytier-windows-x86_64-v2.6.4.zip | head -1   # 已执行：200
   ```
   然后 `/runtime` → `set` → `args`：
   ```
   easytier --platform win32-x86_64 --version 2.6.4 --url http://localhost:18080/runtime/easytier-windows-x86_64-v2.6.4.zip --sha256 27af91e270e554709b048bd32327fefd2dfce5062ae1e8701af7550c6f525f84 --size 32657720 --kind zip
   easytier --platform linux-x86_64  --version 2.6.4 --url http://localhost:18080/runtime/easytier-linux-x86_64-v2.6.4.zip   --sha256 61b659eaedba658fa66fe47d17e1426cdd77e5d02fa15fed447bb4357c09dfd6 --size 25506523 --kind zip
   ```
   （以上两条即 `deploy/runtime-selfhost.mjs` 执行的内容，sha256 与本机 `sha256sum` 一致。`--platform` 可选 `linux-x86_64` `linux-aarch64` `win32-x86_64` `darwin-x86_64` `darwin-arm64`；`--url` 必须命中白名单或 `E7_RUNTIME_URL_EXTRA`；`--kind` 默认 zip。）验证：`curl -s 'http://localhost:18080/api/e7/runtime/manifest?platform=win32-x86_64'`（已执行，返回 easytier 2.6.4 条目）。可选：`/runtime min easytier 2.6.4` 低于此版本禁止入网；`/runtime list`；`/runtime rollback easytier --platform win32-x86_64`。
9. **在频道上开组网**：服务器文字频道 → 频道设置 → 「组网」→ 选后端 `easytier`（或 `headscale`，§8）、节点、区域 → 开启（需要 ManageChannel 权限；只有服务器频道能开，API 为 `PUT /channels/<id>/mesh {provider, region, node_id}`，节点列表来自 `GET /api/e7/nodes`，已执行）。成员在频道里点「加入组网」：桌面端自动下载运行时并起 sidecar，浏览器里只显示手动命令。

---

## 6. 运维

### 6.1 日志与状态

```bash
cd deploy && export DOCKER_CONFIG=<工作区>/.docker-config
docker compose -f docker-compose.local.yml ps                                  # 容器状态（已执行）
docker compose -f docker-compose.local.yml logs -f --tail=100 api              # 跟踪 api（-f 未执行，--tail 已执行）
docker compose -f docker-compose.local.yml logs --tail=50 events autumn january
./start-local.sh                                                               # 探活 + 节点列表
curl -s http://localhost:18080/api/ ; curl -s http://localhost:18080/          # 探活
```

`run-local.sh` 模式看 `deploy/logs/revolt-*.log`。

### 6.2 备份

```bash
cd deploy && export DOCKER_CONFIG=<工作区>/.docker-config && mkdir -p ../backup
# MongoDB（含 Stoat 全部数据 + e7_* 集合）——已执行，本地库约 284 KB
docker compose -f docker-compose.local.yml exec -T database mongodump --archive > ../backup/mongo-$(date +%F).archive
# 对象存储
sudo tar -C data -czf ../backup/minio-$(date +%F).tgz minio
sudo tar -C data -czf ../backup/headscale-$(date +%F).tgz headscale      # 若用了 Headscale（§8）：sqlite + 私钥
# 配置 + 密钥 + 运行时（都很小）
tar -czf ../backup/config-$(date +%F).tgz Revolt.toml stoat.json livekit.yml Caddyfile Caddyfile.local secrets.env e7.env .env .env.web compose.override.yml runtime/
# 恢复 Mongo —— 未实测，先在测试环境验证
docker compose -f docker-compose.local.yml exec -T database mongorestore --archive < ../backup/mongo-<日期>.archive
```

恢复顺序：停 api / events / autumn → 恢复 mongo + minio + `secrets.env`（`REVOLT__FILES__ENCRYPTION_KEY` 必须和 dump 时一致）+ `e7.env`（`E7_SECRET_KEY` 一致）→ `up -d`。

### 6.3 升级流程与重建顺序

1. **同步上游**（可选）：根目录 `scripts/sync-upstreams.sh`（加 `--rebase` 把各仓库 `e7` 分支 rebase 到 `main`），冲突在该仓库 `git rebase --continue`。
2. **后端镜像**：`cd stoat && CARGO_PROFILE_RELEASE_LTO=false cargo build --locked --release -j 5` → `cd ../deploy && ./build-local-images.sh`。上游若新增配置项，用 `./generate_config.sh --overwrite 你的域名` 重生成后把自定义段从 `Revolt.toml.old` 拷回。**不要只构建单个服务**（如 `-p revolt-delta`）：改过 `EventV1`（例如 mesh 的 `MeshNetworkReset` / `MeshMembershipEnded`）后，bonfire（`events` 容器）等所有反序列化事件的进程都要用新二进制，旧 bonfire 收到新事件会报 `Failed to deserialise event` 并**直接断开该用户的 WebSocket**（2026-12-09 实测）。
3. **web**：`cd web && npx -y pnpm@11.3.0 install --frozen-lockfile` → §3.2 的 lingui 两步 → `cd ../../deploy && ./rebuild-web.sh`。
4. **desktop**：按 desktop-build.md 重新 `make`，产物放 `dist/`。
5. **一次性切换**：`docker compose -f docker-compose.local.yml up -d`（只重建镜像 / 配置变了的容器）。若用上游 `compose.yml` 的官方镜像流程，对应的是 `docker compose pull && docker compose up -d`（deploy/README「Updating」）。

顺序理由：web 和 desktop 依赖 api 的新路由（`/e7/nodes`、`/channels/:id/mesh`、`/e7/runtime/manifest`），api 先上，旧客户端只是看不到新入口。

### 6.4 扩展

- `api` / `events` / `autumn` 等无状态，可 `docker compose up -d --scale api=2`（需先去掉任何 `container_name`）；caddy 对 `http://api:14702` 会解析到全部容器 IP 并轮询。
- Mongo / Valkey / RabbitMQ / MinIO 在 compose 里是单节点，上规模后换成托管服务：Mongo 改 `REVOLT__DATABASE__MONGODB`，Redis 改 `REVOLT__REDIS__REDIS` + `REDIS_URI`（两个都要，见 `run-local.sh`），S3 改 `REVOLT__FILES__S3__*`（本地已用 `PATH_STYLE_BUCKETS=true` + 自定义 `ENDPOINT`）。
- 语音多区：`Revolt.toml` 的 `[api.livekit.nodes.<区>]` 可以配多个节点，每个区一个 LiveKit 实例 + 一组 UDP 端口段。
- 组网：每个区域至少一个官方节点（`/node default` 指定默认），社区节点用 `/node offer` 补充；api 每 5 分钟探测已上线节点，连续 3 次失败自动停用并通知节点主（`admin.rs::health_loop`）。

### 6.5 安全加固

- **基础设施只绑 127.0.0.1 或不发布端口**（本地 compose 已如此；别为了调试加 `"27017:27017"`，Docker 会绕过 ufw——deploy/README 的警告）。
- **`E7_SECRET_KEY`**：`chmod 600 deploy/e7.env`，离线备份一份；丢了它库里所有 Headscale api key / 网络密钥都解不开，只能重新 `/node add`。api 日志出现 `E7_SECRET_KEY not set; using an ephemeral key` 说明没生效。
- **TLS**：交给 caddy（自动签发 / 续期）；别在 caddy 前再套一层明文 HTTP 暴露。
- 改掉 compose 里写死的 rabbit / minio 凭证（§4.6）；`secrets.env`、`e7.env` 不进 git。
- 注册策略：`Revolt.toml` 可开邮箱验证 / 邀请制 / 验证码（上游 `Guides.md`）。
- `E7_RUNTIME_URL_EXTRA` 只加你控制的镜像前缀；启动器仍校验 `/runtime set` 登记的 sha256，所以清单本身要可信（只有 `E7_ADMINS` 能写）。
- 保留名规则防止冒充官方（`E7_RESERVED_NAMES_*`），上线后别把它清空。

---

## 7. 故障排查

| 症状 | 原因 | 处理 |
|---|---|---|
| database 容器一直 unhealthy，日志里有 `MongoDB 5.0+ requires a CPU with AVX support` | 服务器 CPU 没有 AVX（便宜 VPS 常见）；MongoDB 5.0+（含默认的 mongo:8）拒绝启动 | Environment 加 `MONGO_IMAGE=docker.io/mongo:4.4`（Stoat 未用到 5.0+ 聚合算子，可用；4.4 已 EOL，长期换有 AVX 的机器再 mongorestore 到 8） |
| 网页上出现 `<文件名>.<hash>` 这样的字符串而不是翻译 | 没先 `lingui extract`，上游 `.po` 落后于源码 | `npx lingui extract && npx lingui compile --typescript` 后重新 `vite build`（README） |
| vite / Rollup 报 `"messages" is not exported` | lingui 默认 CJS 输出 | compile 必须带 `--typescript`（PLAN §1.4） |
| `vite build` 进程消失 / core dump | Node 默认堆不够 | `NODE_OPTIONS=--max-old-space-size=6144`，机器 ≥ 8 GB（README） |
| `pnpm install` 拒绝 / `packageManager` 报错 | pnpm 版本被锁死 11.3.0 | 用 `npx -y pnpm@11.3.0 …` |
| npm 报 EROFS | 缓存目录只读 | `export npm_config_cache=<工作区>/.npm-cache npm_config_store_dir=<工作区>/.pnpm-store`（脚本已内置） |
| vite `Failed to resolve entry`（livekit） | `solid-livekit-components` 没构建 | `(cd packages/solid-livekit-components && pnpm build)` |
| `cargo build` 在 redis-rs 等 crate 报错，明明代码没改 | 用了系统 Rust（>1.92） | 在 `stoat/` 里用 rustup（读 `rust-toolchain.toml`），`rustc --version` 应为 1.92.0 |
| 链接阶段被 OOM killer 杀 / 内存爆 | 默认 LTO 吃内存 | `CARGO_PROFILE_RELEASE_LTO=false`，`-j 5`（README 步骤 1） |
| `build-local-images.sh` 报 `missing ../stoat/target/release/revolt-xxx` | 没编全 8 个服务 | 回到 §3.1 第 1 步（不带 `-p`） |
| docker 报无法写 config / permission denied | `~/.docker` 不可写 | `export DOCKER_CONFIG=<工作区>/.docker-config`（脚本都这么做） |
| 改了 `e7.env` / `Revolt.toml` 不生效 | env_file 在容器创建时读；toml 虽是 bind mount 但服务启动时读一次 | `docker compose -f docker-compose.local.yml up -d api`（改了 toml 就对所有服务 `up -d`） |
| `/node …` 回复「这个命令只对管理员开放」 | user id 不在 `E7_ADMINS`，或改完没重建 api | §5.3 第 2–3 步；注意 id 要完整、逗号分隔、无空格 |
| systembot 不回命令 | 在服务器频道里发的；或不是好友 | 只能私信；先加好友 `systembot`（自动通过） |
| `/node add` 报 `missing --name` / `region must be one of ["cn", "intl"]` | 语法是 `--flag`，不是位置参数 | `easytier udp://ip:11010 --name 名字 --region cn`（§5.3 第 5 步） |
| `/node approve` 回复「先 /node test 通过再批准」 | 没 test 过 | `test <ID>`；探测不到就 `test <ID> -f` 再 `approve <ID> -f` |
| approve 报「IP 归属…和声明的区域 cn 不符」 | 防跨境校验：geo 不是中国 | 节点真的在境外就改 `--region intl`；误判才 `-f`；可换 `E7_GEO_URL` |
| `/runtime set` 报 `url is not on the download allowlist` | URL 不在官方白名单 | 用 GitHub releases / pkgs.tailscale.com 原始地址，或把前缀加进 `E7_RUNTIME_URL_EXTRA` 后重建 api |
| `/runtime set` 报 `--sha256 must be 64 hex characters` | 复制带了文件名等 | 用 `sha256sum 文件 | cut -d' ' -f1`（带 `sha256:` 前缀也能解析） |
| 桌面端「加入组网」下载失败 / 404 | zip 不在 `deploy/runtime/`，或生产 caddy 没有 `/runtime*` 路由 | 放文件；生产 Caddyfile 加 `Caddyfile.local` 里的 `/runtime*` 路由 |
| api 日志 `E7_SECRET_KEY not set; using an ephemeral key` | 没设或格式不对（非 32 字节 base64 / 64 hex） | `openssl rand -base64 32` 写入 `e7.env`，重建 api；已存的密文需重新登记 |
| 重建 web 后页面 404 / 空白 | `vite build` 重建了 dist 目录，容器还挂着旧 inode | `./rebuild-web.sh`（内部 `stop web` + `up -d web`） |
| 上传 502 / autumn 报 S3 错误 | minio 没起或 bucket 没建 | 看 `createbuckets` 日志；本地 minio 映射在 19000（9000 被占） |
| `run-local.sh` 起的服务 presence 连不上 redis | `redis_kiss` 读 `REDIS_URI`，默认 `localhost` 解析成 ::1 | 脚本已导出 `REDIS_URI=redis://127.0.0.1:6379`；容器里镜像固定 `redis://redis` |
| 注册返回 401 | 邮箱域名在一次性邮箱黑名单（如 `example.com`） | 用真实域名 |
| 改了端口后 API / WebSocket 连不上 | `Revolt.toml` `[hosts]`、`stoat.json`、`.env.web`、caddy 映射不同步 | 四处一起改（PLAN §1.4） |
| 语音能进但开视频就被踢 | 分辨率超 `video_resolution` | `generate_config.sh` 第二问答 Y，或手改 `[features.limits.*]`（deploy/README） |
| 放在 nginx 后 WebSocket 断开 | 没透传 Upgrade 头 | §5.2「放在已有 nginx 后面」 |
| 桌面端连的是 localhost | 没设 `E7_WEB_URL` | 启动前 `export E7_WEB_URL=https://你的域名` |
| Linux 桌面端首次组网弹认证 | 需要 `setcap cap_net_admin,cap_net_raw+eip` 给 easytier-core（每版本一次） | 正常现象，输入密码；仅测试可 `E7_SKIP_CAP=1` |
| Windows 组网无网络 / 被 UAC 拦 | 创建 TUN 需要管理员权限；杀软可能误报未签名程序 | 以管理员运行；签名前把 `~/.e7/runtime/` 加白名单（desktop-build.md） |
| 升级后 `generate_config.sh` 拒绝运行 | 已有 `Revolt.toml` 不带 `--overwrite`；或 overwrite 时缺 `secrets.env` | 先把旧密钥拷进 `secrets.env`，再 `--overwrite`；自定义段从 `.old` 拷回 |
| 想清空本地数据重来 | `down -v` 对 bind mount 无效 | `sudo rm -rf deploy/data/{db,minio,rabbit}` 后 `up -d`（先备份） |
| `/node add headscale` 回复「Headscale API 不可达，未保存」 | api 容器到 `http://headscale:8080` 不通（服务没起 / 不在同一 compose 网络）或 key 错（401） | `curl -s http://127.0.0.1:18081/health` 应为 `{"status":"pass"}`；url 必须写 `http://headscale:8080`，不是 `127.0.0.1:18081`；key 重新 `apikeys create` |
| headscale 容器反复重启 | `config.yaml` 的 `unix_socket` 为空 | 保留 `/var/run/headscale/headscale.sock`；看 `docker compose logs headscale` |
| 成员能入网但同房间互相 ping 不通 | ACL 里缺该房间（多 api 实例并发时可能短暂丢失，fail-closed） | 等 5 分钟 `sync_policy`；`/node test <id>` 看 API 延迟；核对 headscale-plan.md §5 |
| 跨房间 `tailscale ping` 报 `no matching peer` | 预期：房间隔离 ACL | 不是故障 |
| Windows 虚拟机里桌面端入网失败 | `--login-server` 是虚拟机访问不到的地址 | 虚拟机用 `http://10.0.2.2:18081`，本机 Linux 用 `http://127.0.0.1:18081`，生产用 `https://hs.<域名>` |
| 加入 headscale 房间后原来的 Tailscale 网络掉了 | 一个 tailscaled 只能登一个控制面，`tailscale up` 会顶掉 | 预期行为；离开时我们只 `down`，需用户自行重新登录原网络 |
| LAN 发现类游戏找不到主机 | Tailscale 是 L3 无广播 | 改用 `easytier` 后端，或游戏里填成员虚拟 IP 直连（§8.7） |
| 本地开发 DERP 区域不可用 / NAT 后两端连不上 | 内置 DERP 要求 https | 开发环境只能直连；生产必须 TLS（§8.8） |
| 桌面端拒绝安装 tailscale 运行时 | 版本低于 `/runtime min tailscale`（1.80），或 `--kind` 与平台不匹配 | linux 用 `tgz`、windows 用 `msi`；`/runtime list` 核对 |

---

## 8. Headscale（自建 Tailscale 控制面，第二种组网后端）

状态：**已实现并本地冒烟通过**（2026-12-06，headscale v0.29.8，tailscale 1.106.4）。设计方案、API 事实核对与完整实施记录见 [headscale-plan.md](headscale-plan.md)，本节只讲部署与运维要点。频道开组网时 `provider` 可选 `easytier`（默认）或 `headscale`；后者成员用 **Tailscale 客户端**入网，控制面必须是我们自己部署的 Headscale（`/node add headscale` 只对管理员开放，永远不接受用户自带的）。

### 8.1 组件与三个地址

compose 服务 `headscale`（`docker-compose.local.yml`）：镜像 `docker.io/headscale/headscale:0.29.8`（distroless，入口 `/ko-app/headscale`），`command: serve`，挂载 `./headscale/config.yaml → /etc/headscale/config.yaml`（只读）和 `./data/headscale → /var/lib/headscale`（sqlite + noise / DERP 私钥），端口 `127.0.0.1:18081→8080`、`127.0.0.1:3478/udp`（内置 STUN），网络别名 `headscale`。上游 `compose.yml` 里也加了同一个服务，只发布 `3478:3478/udp`，HTTP 由 Caddy 反代。

| 名字 | 本地开发 | 生产 | 谁用 |
|---|---|---|---|
| API url（`/node add headscale <url>`） | `http://headscale:8080`（compose 别名） | 同左（同一 compose 网络） | api 容器调 Headscale API v1 |
| 登录服务器（`--login-server`，省略时 = API url） | Windows 虚拟机 `http://10.0.2.2:18081`；本机 Linux `http://127.0.0.1:18081` | `https://hs.<域名>`（Caddy 终止 TLS，反代 headscale:8080） | 成员的 Tailscale 客户端 |
| Headscale 自己的 `server_url`（config.yaml） | `http://10.0.2.2:18081` | 同登录服务器 | Headscale 生成 DERP 地址、校验 |

`deploy/headscale/config.yaml` 要点（文件里有逐行注释）：`policy.mode: database`（api 通过 `PUT /api/v1/policy` 全量下发房间隔离 ACL，`db` 不被接受，**不要手工改策略**）；`prefixes.v4: 100.64.0.0/10`；`dns.magic_dns: false`；`node.expiry: 0`（节点不过期，生产建议 168h）；`unix_socket` 必须非空否则起不来；内置 DERP **要求 https**，开发用 http 时该区域对客户端不可用（仍可直连）。改完配置：`docker compose -f docker-compose.local.yml up -d --force-recreate headscale`。

### 8.2 部署、生成 API key、登记节点（精确命令，已实测）

```bash
cd deploy && export DOCKER_CONFIG=<工作区>/.docker-config
# 1) 起控制面（首次自动生成 noise / derp 私钥到 data/headscale）
docker compose -f docker-compose.local.yml up -d headscale
curl -s http://127.0.0.1:18081/health            # 已执行：{"status":"pass"}（/healthz 是 404）

# 2) API key（90 天），别提交到仓库；-T 关掉 tty，输出带 \r 要去掉，最后一行才是 key
KEY=$(docker compose -f docker-compose.local.yml exec -T headscale /ko-app/headscale apikeys create --expiration 90d | tr -d '\r' | tail -1)
```

3) 登记：在 `@systembot` 私信里 `/node` → `action` 选 `add` → `args`（flag 形式，语法见 `rooms/src/commands.rs::parse_node`）：

```
headscale http://headscale:8080 --api-key $KEY --name 本地Headscale --region cn --login-server http://10.0.2.2:18081
```

- `--api-key` 也可以作为第二个位置参数直接跟在 url 后；`--login-server` 可省略（= API url）。
- **入库前 api 先用这把 key 调 `GET /api/v1/user`**，不通就回「Headscale API 不可达，未保存：…」且不落库；通过则回复「已添加 Headscale 实例 … API 已验证（57ms）。API key 已加密保存，不会回显。成员客户端的登录服务器：http://10.0.2.2:18081」。
- 之后和 EasyTier 节点一样：`/node list`（`| headscale | 本地Headscale | cn | 已上线 | ok 82ms | 官方 |`）、`/node test <id>`（一次带鉴权的 API 调用，延迟即结果）、`/node disable / enable / retire / default`。`health_loop` 每 5 分钟探测，连续 3 次失败自动停用。
- key 用 `E7_SECRET_KEY`（§4.5）AES-256-GCM 加密存 `e7_providers.secret`。管理员发的命令消息本身留在私信里（含 key）；泄漏了就在容器里 `headscale apikeys expire …` 再重新 `/node add`。

### 8.3 运行时清单（桌面端下载 Tailscale）

`/runtime` → `set` → `args`（URL 在内置白名单 `https://pkgs.tailscale.com/` 内，不需要 `E7_RUNTIME_URL_EXTRA`；sha256 取自 pkgs.tailscale.com 2026-12-06，上线前重新核对）：

```
tailscale --platform linux-x86_64 --version 1.106.4 --url https://pkgs.tailscale.com/stable/tailscale_1.106.4_amd64.tgz --sha256 b2ed0c7b6109669d690ceef57e9112a0fc24f45c5cafacdc2ae999a91d1050f1 --kind tgz --size 41759804
tailscale --platform win32-x86_64 --version 1.106.4 --url https://pkgs.tailscale.com/stable/tailscale-setup-1.106.4-amd64.msi --sha256 9686848637e3f499532ef714bfe30709b15515f2b9a7173da95cc0ca549ac3ad --kind msi --size 172766720
```

再执行 `/runtime min tailscale 1.80`（headscale 0.29 拒绝低于 1.80 的客户端，桌面端低于 min_version 直接拒绝入网）。linux-aarch64 用 `tailscale_1.106.4_arm64.tgz`，sha256 需自行计算后登记。

### 8.4 冒烟

```bash
cd deploy && HS_API_KEY=$KEY node smoke-headscale.mjs     # 需要 docker.io/tailscale/tailscale:latest；管理员账号须在 E7_ADMINS 里
cd ../stoat && cargo test -p revolt-rooms                  # 12 passed（含对 mock Headscale API 的全流程与 ACL 断言）
```

`smoke-headscale.mjs`：用管理员账号走 `@systembot` 登记节点 → `/node test` → 建服务器 / 频道 → `PUT /channels/:id/mesh {provider:"headscale"}` → 校验 Headscale 里出现用户 `e7-room-<频道id小写>` 且 ACL 含该房间 → 拉 bundle → 用 bundle 里的 key + hostname 起真实 Tailscale 容器注册 → `GET /channels/:id/mesh` 看到 `members: online:100.64.0.x` → 第二个成员加入、同房间 `tailscale ping` → `DELETE /channels/:id/mesh` 后用户与 ACL 条目消失、容器掉线 → `/node retire`。脚本结束时会删掉自己登记的节点，所以之后要重新执行 §8.2 第 3 步。

### 8.5 房间生命周期与隔离（api 自动做，运维只需知道）

| 触发 | Headscale API | 我们存的 |
|---|---|---|
| 开启组网 `PUT /channels/:id/mesh {provider:"headscale"}` | `POST /api/v1/user {name:"e7-room-<频道id小写>"}`，然后**全量重生成 ACL** | `e7_networks`：`provider_ref=<headscale 用户 id>`，`subnet=null`（IP 由 Headscale 分配） |
| 成员拉 bundle `PUT /channels/:id/mesh/bundle {confirm:true}` | `POST /api/v1/preauthkey`（单次使用，默认 1 小时过期） | 返回 `{provider:"headscale", headscale:{login_server, auth_key, hostname}}`，`hostname = e7-<用户id小写>` |
| 成员状态 `GET /channels/:id/mesh` | `GET /api/v1/node?userId=<房间用户 id>` | 服务端视图覆盖心跳：有节点 → online/offline，`virtual_ip` = 节点第一个 IPv4 |
| 关闭组网 `DELETE /channels/:id/mesh` | 先删房间用户下所有节点（Headscale 拒绝删还有节点的用户），再删用户，再重生成 ACL | 删 `e7_networks / e7_meshes / e7_mesh_members` |
| 每 5 分钟 reconcile | 同一成员只留最新 / 在线的节点，删过期节点，然后 `sync_policy` | — |

- **ACL 隔离是硬要求**（Headscale 默认全 tailnet 互通）：每个 `e7-room-*` 用户只能访问自己，未列出的一律拒绝；实测跨房间 `no matching peer`。多 api 实例并发开关房间时 ACL 可能短暂丢失，后果是该房间成员互不相通（fail-closed），5 分钟内自愈。
- 相关环境变量（api 容器，写 `e7.env`）：`E7_HEADSCALE_KEY_TTL_HOURS`（preauth key 有效小时数，默认 1）、`E7_HEADSCALE_EPHEMERAL=1`（节点离线 30 分钟后自动删除，代价是离线成员从控制面消失）。
- 节点 → 成员映射靠 hostname `e7-<ulid>`；同一 hostname 重注册会多出 `<name>-1` 节点，两者都算该成员，由 reconcile 清理。

### 8.6 桌面端 sidecar（`desktop/src/native/rooms.ts`）

1. **运行时**：从 `/e7/runtime/manifest` 取名字为 `tailscale` 的条目，按 `kind`：`tgz`（Linux 推荐）下载 → sha256 → 解压到 `~/.e7/runtime/tailscale/<版本>/` → 给 `tailscaled` setcap（pkexec/sudo，每版本一次）；`msi`（Windows）下载 → sha256 → `msiexec /i … /qn /norestart`（UAC）→ 用 `C:\Program Files\Tailscale\tailscale.exe` 和系统服务；`system`（发行版包 / macOS）只检测 CLI 与守护进程是否可达。版本低于条目 `min_version` 直接拒绝。
2. **启动**：Linux 跑自己的 `tailscaled --statedir=~/.e7/runtime/tailscale/state --socket=…/tailscaled.sock`（不碰系统 tailscaled）；Windows 用系统服务。
3. **入网**：`tailscale up --login-server <login_server> --authkey <auth_key> --hostname <hostname> --accept-routes=false --accept-dns=false [--force-reauth]`。
4. **状态**：`tailscale status --json` → `BackendState`、`Self.TailscaleIPs[0]` = 虚拟 IP、`Peer{}` → 成员列表（直连 / 中继、延迟）。
5. **离开**：`tailscale down`；加入前没登录过（是我们登的）再 `tailscale logout`；杀掉自己起的 tailscaled。加入前已登录别的网络只 `down` 并提示重新登录。
6. **路由守卫**（Linux）：每 30 秒检查 tailscale0 上的路由，目的地不在 `100.64.0.0/10` 或默认路由走它 → 断开 + 上报。

### 8.7 与 EasyTier 的取舍（选哪个后端）

| | EasyTier（默认） | Headscale / Tailscale |
|---|---|---|
| 靠 UDP 广播找主机的 LAN 游戏（红警、帝国等） | 大概率可用（需实测） | **不可用**：L3 无广播，只能游戏里填成员 IP 直连 |
| 成员状态 / IP | 靠客户端心跳 | 控制面直接可见（掉线成员也显示离线 + IP） |
| 控制面 | 无（可开放社区中继节点） | 必须自建，每个区域一套 |
| 客户端 | 内嵌运行时，setcap / UAC 一次 | 需 Tailscale 客户端（Windows 装 MSI）；一个 tailscaled 只能登一个控制面 |
| 中继 | 公共 / 社区 easytier 节点 | 内置 DERP（要 TLS），与控制面同机 |

### 8.8 生产要点

- `Caddyfile` 末尾已有注释掉的站点块，去掉注释换成域名：`hs.<域名> { reverse_proxy http://headscale:8080 }`（TLS 自动）；`compose.yml` 的 headscale 已发布 `3478:3478/udp`，**防火墙放开 UDP 3478**（STUN）。
- `headscale/config.yaml`：`server_url: https://hs.<域名>`（与 `--login-server` 一致）；`trusted_proxies` 填 compose 网络段（否则客户端可伪造来源 IP 头）；`node.expiry` 建议 168h；内置 DERP 需要 TLS，开发环境的 http 下 NAT 后两端可能连不上。
- 每个区域单独实例（cn 房间只配 cn 节点，服务端按 region 过滤）；API key 定期轮换；升级 Headscale 前重跑 `smoke-headscale.mjs`（0.29 的 API 字段都在 headscale-plan.md §12 核对过）。
- 回滚：频道设置里把后端改回 EasyTier，Headscale 用户随关闭自动删除。

## 9. 组网成员管理（踢人 / 封禁 / 自动清理）

> 客户端入口：组网频道右侧「组网成员」里点击成员打开**成员管理卡片**（服务器所有者 / e7 管理员可见操作，其他成员只看信息）。

### 9.1 接口（都要 `ManageChannel`，内部再查 `can_manage` = 服务器所有者或 `E7_ADMINS`；返回最新的 `MeshInfo`，其中带 `can_manage`）

| 接口 | 作用 | 记录 |
|---|---|---|
| `DELETE /channels/:id/mesh/members/<user>` | **踢出**：断开该成员的网络，可以立即重新加入 | 删成员记录 |
| `PUT /channels/:id/mesh/members/<user>/ban` `{minutes?}` | **禁止加入** `minutes` 分钟，缺省 / 0 = 永久；同时断开 | 记录保留，`banned_until` + 状态 `banned` |
| `DELETE /channels/:id/mesh/members/<user>/ban` | **解除禁止** | 删成员记录 |

被踢 / 被禁止 / 解除都会收到 `@systembot` 私信。服务器级踢人 / 封禁 / 自己退出导致断网也会私信（仅当时在线的人）。

### 9.2 两个后端的差别（决定了"踢"的代价）

| | Headscale（Tailscale） | EasyTier |
|---|---|---|
| 凭据 | 每人一次性 preauth key（1h），身份是控制面里的 node | 整个房间共享一个 secret |
| 踢 / 封禁做什么 | 删掉他的 node → 立刻 `NeedsLogin`，**对其他人零影响**；本人收到 `MeshMembershipEnded` 事件立刻断开 | 删记录 + **换 secret**：旧 secret 立刻失效；服务端推 `MeshNetworkReset`，其他客户端**立刻**（1–2s）重拉 bundle 重连；没收到事件的（老客户端）在下一次心跳（≤30s）拿到 `SecretRotated` 重连 |
| 踢离线的人 | 删 node（如果有） | 不换 secret（没人需要重连） |
| 封禁 | 删 node | **一定换 secret**（旧 secret 已经在他手里） |
| 非我方客户端 | 控制面删 node 即断，hostname 不是 `e7-<用户id>` 的 node 视为陌生节点，健康循环 / 踢人时一并删 | 只能靠换 secret + 禁止拉新 bundle；在换 secret 之前他手里的旧 secret 仍可用 |

所以：**EasyTier 频道别在有人联机时踢人**（其他人的联机会断一次，≤30 秒自动恢复）；Headscale 频道随时可以。

### 9.3 自动清理（不依赖客户端配合）

- **推送事件**（bonfire，`EventV1` 新增两个变体，按用户频道发）：`MeshMembershipEnded {channel, banned}` 给被踢 / 被封 / 被移出服务器的人——客户端立刻断开并弹一条 snackbar 说明原因；`MeshNetworkReset {channel}` 给换锁后房间的其他成员——客户端立刻重拉 bundle 重连。心跳的 `SecretRotated` / `MeshKicked` 仍是兜底。

- **心跳兜底**（`PUT /channels/:id/mesh/heartbeat`）：心跳者不再是服务器成员 → 服务端当场把他从网络摘掉并返回 `NotServerMember`；被踢 `MeshKicked`、被禁 `MeshBanned`、secret 已换 `SecretRotated`、频道组网已关 `MeshUnavailable`。客户端按 `type` 处理：前两种断开、`SecretRotated` 自动重拉 bundle 重连。
- **上游 hook**（delta 各加一行，best-effort）：服务器踢人 / 封禁 / 退出 → 摘掉该人在该服务器所有组网频道里的连接（当时在线且是 EasyTier 才换 secret）；频道删除 → 关闭该频道组网；服务器删除 → 关闭其全部组网。
- **健康循环**（每 5 分钟）：记录里已不在服务器的成员 → 摘掉；Headscale → ACL 重同步、剪重复 / 过期 node、删陌生 node；EasyTier → 定时换 secret（§4.5 两个变量）。

### 9.4 边界（要知道）

- 组网是信任域不是安全边界：房间里的成员本来就能访问彼此电脑（加入前的安全提示）。上面防的是"被踢 / 被封的人继续连"和"外人拿到 secret"，不防"房间里的人用别的客户端"。
- 封禁期间 Headscale 节点的 hostname 不算"已知"，他用封禁前拿到的 key（1 小时内有效）注册的 node 会在下一次健康循环被删掉。


## 10. 把无头 Linux 服务器接进频道组网（游戏服 / 任何 TCP 服务）

让一台**没有桌面**的机器成为频道的组网成员；它上面的服务只绑虚拟 IP，于是只有频道成员能连。工具：`deploy/e7-mesh-join.mjs`（零依赖 Node 脚本，和桌面端 sidecar 同一套协议：拉 bundle → 起 `easytier-core` / `tailscale up` → 30 秒心跳 → 按服务端的类型化错误与推送事件重连或退出）。

### 10.1 身份：一个 bot（推荐）或一个专用账号
- **bot**：网页「设置 → 我的机器人 → 创建」，复制 token；服务器所有者在机器人页把它**邀请进服务器**。成员列表里它带机器人标，能踢能封，和真人一样。
- **账号**：注册一个专用账号（如「MC服务器」），用登录响应里的 session token（`E7_TOKEN_KIND=session`）。

### 10.2 服务器上（systemd，非 root，不用 setcap）
```bash
sudo cp deploy/e7-mesh-join.mjs /usr/local/bin/e7-mesh-join.mjs
sudo cp deploy/e7-mesh-join.service /etc/systemd/system/
sudo cp deploy/e7-mesh-join.env.example /etc/e7-mesh-join.env && sudo chmod 600 /etc/e7-mesh-join.env
# 编辑 /etc/e7-mesh-join.env：E7_API（https://域名/api）、E7_TOKEN、E7_CHANNEL（频道 URL 最后一段）
sudo systemctl daemon-reload && sudo systemctl enable --now e7-mesh-join
journalctl -u e7-mesh-join -f        # 看到 ONLINE easytier 10.127.x.y
```
- Node ≥ 18 即可；unit 里 `AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW` 让 `DynamicUser` 也能建 TUN。
- **EasyTier 房间**：脚本自己下载运行时并做 sha256 校验（`/var/lib/e7-mesh-join/runtime`）；有发行版装的 `easytier-core` 可用 `E7_EASYTIER_CORE` 指定。
- **Headscale 房间**：装 tailscale 并让 `tailscaled` 跑着；注意加入会**把这台机器的 tailscale 切到本站控制面**。
- 上线后脚本往频道发一条「🎮 主机名 已加入组网：IP:端口」（`E7_ANNOUNCE=0` 关、`E7_ANNOUNCE_PORT` 改端口）。

### 10.3 把服务绑到虚拟 IP
- Minecraft：`server.properties` → `server-ip=10.127.x.y`。同一账号的虚拟 IP **永远不变**，设一次就行；成员在 MC 里填成员列表复制的 `IP:25565`。
- 任何 HTTP / TCP 服务同理 bind 虚拟 IP；要更细再开应用自己的白名单。
- 宿主机的局域网 / 公网 IP 上不监听 → 非成员连不上；房间之间本来就隔离（EasyTier 每房间独立网络名 + 密钥 + 网段，Headscale 每房间独立 user + ACL）。

### 10.4 生命周期
- EasyTier 换锁时脚本自动重连：Node ≥ 22 走 bonfire 推送 1–2 秒，否则 ≤30 秒（心跳 `SecretRotated`）。定时换锁的"有人在线就延期"**只数真人**，7×24 的 bot 不会让房间永远"有人"。
- 被踢 / 被封 / 被服务器踢出 / 频道组网关闭或频道删除：脚本发一条 offline 心跳后**退出码 0**（systemd `Restart=on-failure` 不会循环重启）；要重新接入：`systemctl restart e7-mesh-join`。
- **整机失联（2026-12-10 实际发生过，已修）**：第一版脚本没有桌面端 sidecar 的路由守卫。房间网段 `10.127.x.0/24` 若与服务器局域网重叠、或对端往 TUN 推了默认路由，SSH 回包就全进隧道。现在两道保险：① **入网前**把房间 /24 和本机全部路由 / 网卡比对，重叠直接拒起（exit 2，日志写明和谁重叠）；② **入网后**每 10 秒检查 TUN 上只能有房间 /24，出现任何别的路由立即杀 core、发 offline、exit 2（systemd 不重启）。**救砖**：带外控制台执行 `sudo systemctl disable --now e7-mesh-join; sudo ip link del tun0`——杀 easytier-core 进程没用（脚本会重拉），要停的是服务；服务是 enabled 的，重启机器会再起来，重启后要立刻在控制台停它。
- 验证脚本：`node deploy/smoke-headless-mesh.mjs`（完整：bot 入网 → HTTP 服务绑虚拟 IP → 另一成员在容器里穿过组网访问 → 频道公告 → 踢人后退出；`QUICK=1` 只验预检 / 守卫 / 干净退出）。

