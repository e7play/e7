# Stoat 解耦清单与路线图（品牌 / AGPL / 运维 / 上游同步）

> 状态：**清单完整，P0 桌面部分已落地**（2026-12-06）。本文是 e7 对四个 fork（`stoat/`、`web/`、`desktop/`、`deploy/`）+ 外层仓库里所有 Stoat 耦合点的总账：每一项写明是什么、在哪、为什么要紧、怎么解、多大工作量。之后是 AGPL-3.0 合规清单、上游同步策略和 P0/P1/P2 路线图。
> 相关：[PLAN.md](PLAN.md) §"许可与品牌"、[deployment.md](deployment.md)（生产部署）、[desktop-build.md](desktop-build.md)。上游对第三方实例的要求（原文）：<https://developers.stoat.chat/faq/>。
> 本文只列事实与做法；`web/` 的实现由 web-brand 同学负责，这里只列**剩余项**。

## 0. 一页结论

| # | 项 | 仓库 | 性质 | 解法 | 工作量 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| 1 | Discord RPC 用 Stoat 的 Discord 应用 + "Join Stoat" 按钮 | desktop | **法律**（借他人应用、替 Stoat 宣传） | env 配置，默认关 | S | P0 | ✅ 本次 |
| 2 | 生产 `compose.yml` 跑的是**上游官方镜像**（没有 e7 代码） | deploy | **运维** | 镜像指向自己的 registry | M | P0 | ✅ 生产用 `docker-compose.prod.yml` / `dokploy`（`ghcr.io/e7play/e7`，CI 出镜像）；上游 `compose.yml` 仍指向官方镜像、项目名已改 `e7`——别用它起生产 |
| 3 | 登录页 / 建服 / 建 bot 弹窗链到 stoat.chat 的条款、指南、"下载桌面端" | web | **法律 + 错误外链** | 读 `/e7/config` 的 links，未设则隐藏 | S | P0 | ✅ task-9 |
| 4 | 邮件模板：`production=true` 会发 "Sent by Stoat / Revolt Platforms Ltd." | stoat | **法律** | 保持 false + 品牌字段配置化 | M | P0 | ✅ 12-08：`templates/e7/`（HTML+文本）+ 启动时从 `/links` 注入品牌，与 `production` 无关；上游模板未动 |
| 5 | `forge.config.ts` publishers 指向 `stoatchat/for-desktop` | desktop | 运维（发错仓库） | 改成自己的 owner | S | P0 | ✅ 读 `E7_UPDATE_REPO`，未设用占位 owner 快速失败 |
| 6 | 四个 fork + e7 crate 的源码尚未公开发布 | 全部 | **法律**（AGPL §13） | fork + 推送 + E7_SOURCE_URL | S | P0 | ✅ 五个仓库在 github.com/e7play 公开；桌面 CI 烧入 `E7_SOURCE_URL=<fork>/tree/<sha>`；README 有源码节 |
| 7 | 托盘 / 自启 / 设置页仍叫 "Stoat" | desktop + web | 品牌 | 桌面 + web 桌面设置页 / About 卡 | S | P1 | ✅ task-8/9 |
| 8 | 客户端默认 API/WS 主机、Android 提示、changelog、状态页都是 stoat.chat | web | 品牌 + 运维 | 同源默认 / env 化 / 隐藏 | M | P1 | ✅ task-9（Android 提示仍按官方域名判断，见 W3） |
| 9 | 品牌资源（wordmark、图标、deploy/assets 子模块）全是 Stoat 的 | web + deploy | **法律**（不得用其品牌宣传） | 换自有资源 | L（需设计） | P1 | ⬜ |
| 10 | fork 上的上游 CI（release-please、docker push、webhook） | stoat + web + desktop + deploy | 运维 | 禁用 / 裁剪 workflows；stoat + web 的替代 CI 已写（`e7-images.yaml` / `e7-web.yaml` → `ghcr.io/e7play/e7/*`，见 [deployment.md](deployment.md) §3.4） | S | P1 | ✅ 12-08：上游 workflow 文件已从四个 e7 分支删除（stoat 留 `rust.yaml` + `e7-images.yaml`，web 留 `build-and-test.yml` + `e7-web.yaml`）；`rust.yaml` 要 self-hosted runner，建议在 GitHub 上 Disable |

工作量口径：**S** ≤ 1 小时；**M** 半天；**L** 1–2 天；**XL** 更久或需要设计资源。

---

## 1. 耦合点清单

每条按 **是什么 / 在哪 / 为什么要紧 / 怎么解 / 工作量** 写。"解法"分两类：**配置驱动**（不改上游代码，改 Revolt.toml / env / 构建参数即可，rebase 零冲突）和 **代码替换**（必须改上游文件或新增文件）。

### 1.1 `stoat/`（Rust 后端）

| # | 是什么 | 在哪 | 为什么要紧 | 怎么解 | 工作量 |
|---|---|---|---|---|---|
| S1 | 默认主机名 `*.revolt.chat`（开发默认值） | `stoat/crates/core/config/Revolt.toml:19-23`；开发用 `stoat/Revolt.toml:21-25` | 运维：忘了覆盖就指向别人的域名 | **配置驱动**：`deploy/generate_config.sh` 已按域名生成 `Revolt.toml`；本地 `deploy/Revolt.toml` 已是 `localhost:18080`。不改 | — |
| S2 | `production` 标志**只对 revolt.chat / stoat.chat 自动置真** | `stoat/crates/core/config/src/settings.rs:522-527`（含 https 且含这两个域名才 `production = true`）；`stoat/crates/core/config/Revolt.toml:1` 默认 `production = false` | **法律 + 运维**：这个标志同时决定邮件模板（见 S3）、Discover 接口（`stoat/crates/delta/src/routes/bots/discover/`、`servers/discover/`）和一个迁移（`stoat/crates/core/database/src/models/admin_migrations/ops/mongodb/scripts.rs:1543`）。我们的域名永远不会触发它，当前实际值 = false。若有人手写 `production = true` 以为"这是生产环境"，就会发 Stoat 公司署名的邮件 | 保持 false；在 [deployment.md](deployment.md) 加红字说明；**代码替换**（P2）：给 `Settings` 加 e7 专用的 env 读取，把"邮件用哪套模板"和 production 解耦 | S（文档）/ M（代码） |
| S3 | 邮件模板：标题 "Verify your Stoat account."、HTML 里 `https://stoat.chat/favicon-stoat.svg`、落款 "Sent by Stoat / Made in Europe / Revolt Platforms Ltd. … Registered Office" | 标题：`stoat/crates/core/database/src/util/email.rs:106-118`；模板：`stoat/crates/core/database/templates/{verify,reset,reset-existing,deletion,suspension}.html` + `.txt`；`policy-change.original.html` 未被引用 | **法律**：`production=true` 时发出的邮件以 Stoat 公司名义落款（公司注册号、注册地址）。`production=false` 走 `*.whitelabel.txt`（纯文本，"This email has no association with Stoat or Revolt Platforms Ltd." + 链到 `developers.stoat.chat/faq/`），合规但无 HTML 版、且带一个 stoat.chat 外链 | **代码替换**（P1/P2）：模板里的品牌字段（名称、logo URL、支持链接、落款）改成从 `[api.smtp]` / env 读取；e7 自己的 HTML 模板放 `templates/e7/`；`email_templates()` 加一个 e7 分支（独立文件，不碰上游模板） | M |
| S4 | OpenAPI/Swagger 元数据：x-logo `stoat.chat/header.png`、"Stoat API"、servers `api.stoat.chat` / `beta.stoat.chat`、contact `contact@stoat.chat`、"Stoat Developer Documentation" | `stoat/crates/delta/src/routes/mod.rs:80-212`；UI 挂在 `/api/swagger/`（`stoat/crates/delta/src/main.rs:58-59,100`） | 品牌：公开的 API 文档页标着 Stoat 和别人的服务器地址 | **代码替换**：在 `custom_openapi_spec()` 里读 env（`E7_API_TITLE`、`E7_CONTACT_EMAIL`、`E7_DOCS_URL`），默认值用 e7；或生产关闭 `swagger` feature（`stoat/crates/delta/Cargo.toml:61`） | S |
| S5 | 根路由字段名 `stoat` / `revolt` 及其文档注释 "Stoat API Version" | `stoat/crates/delta/src/routes/root.rs:164-177` | API 契约（客户端读这两个字段）；注释只是文档 | **不动**。字段名改了会破坏客户端；注释属 P2 化妆 | — |
| S6 | 实例没有"应用名"配置项：`Revolt.toml` / `stoat.json` 都没有 name 字段 | `deploy/stoat.json` 只有 `{"api": ...}`；`stoat/crates/core/config/Revolt.toml` 无 app name | 品牌：实例名实际烧在**前端构建**（见 W20/W21）和 Swagger（S4）里，后端改配置改不掉 | 在前端解决（W20/W21）；后端不需要改 | — |
| S7 | SMTP 发件人默认 `noreply@example.com`；`stoat/Revolt.toml:36-47` 开发默认 `development@revolt.chat` / `support@revolt.chat` | `stoat/crates/core/config/Revolt.toml:48-58`（`from_address` 在 `:54`）；`deploy/Revolt.toml` 当前**没有** `[api.smtp]`（邮箱验证关闭） | 运维 + 法律：一旦启用邮件必须用我们域名的发件人；用 revolt.chat 地址会被拒/被当垃圾邮件 | **配置驱动**：`deploy/Revolt.toml` 加 `[api.smtp]`（host / from_address / reply_to 用自己的域名） | S |
| S8 | 预留用户名 "Admin"/"Revolt"/"Stoat"（校验 + 测试） | `stoat/crates/core/database/src/models/users/model.rs:913,995` | 正向：防止用户冒充官方，**保留**；e7 自己的保留名单在 `stoat/crates/services/e7/src/reserved.rs`（"e7"、"官方"、"e7管家"…） | 不动 | — |
| S9 | 推送：APNs topic `chat.revolt.app`（iOS 包名） | `stoat/crates/core/config/Revolt.toml:180` | 运维：只在我们真跑 APNs 时才生效；没有 iOS 客户端前无关 | **配置驱动**，不改 | — |
| S10 | 对外 UA 暴露上游仓库：`January/2.0; +https://github.com/stoatchat/stoatchat` | `stoat/crates/services/january/src/requests.rs:438` | 运维：被代理的站点看到的是 Stoat 官方 UA，出问题时算在别人头上；规范要求 UA 标识**运营者** | **代码替换**：改成 e7 自己的 UA，带我们的源码 URL（env） | S |
| S11 | 启动日志 "Starting the Stoat file server!" | `stoat/crates/services/autumn/src/main.rs:40` | 化妆 | P2 顺手改 | S |
| S12 | 所有 crate 的 `repository = "https://github.com/stoatchat/stoatchat"`；e7 crate 没写 repository/authors | 各 `Cargo.toml`（如 `stoat/crates/core/config/Cargo.toml:8`）；`stoat/crates/services/e7/Cargo.toml` | 法律：上游元数据**保留**（出处署名）；e7 crate 应补 `repository`（fork 地址）、`authors`，`license = "AGPL-3.0-or-later"` 已有 | **配置驱动**：fork 建好后补两行 | S |
| S13 | 上游 CI：`docker.yaml` 硬编码推 `ghcr.io/stoatchat/{api,events,…}`，`release.yaml` / `publish-crates.yml` / `release-webhook.yml` 用 Stoat 的 secrets | `stoat/.github/workflows/`（`docker.yaml:125-126` 起） | 运维：fork 上开启 Actions 后会白跑并尝试推别人的命名空间（无权限则失败）；`renovate`/git-town 也是别人的流程 | **代码替换**：fork 上禁用 Actions，或删除除 `rust.yaml`（lint/test）外的 workflows；自己的镜像 CI 另写。**已写**：`stoat/.github/workflows/e7-images.yaml`（push `e7` / `e7-v*` → `ghcr.io/e7play/e7/base:<sha>` + 8 个服务镜像；`stoat/Dockerfile` 补了 e7/rooms 两个成员的 COPY + stub，服务 Dockerfile 加 `ARG BASE_IMAGE`）；剩下的只是在 GitHub 上把上游 workflows 逐个 Disable（`rust.yaml` 也要——它要 `arc-runner-set`；清单见 deployment.md §3.4） | S |
| S14 | 上游 README / CHANGELOG | `stoat/README.md`、`stoat/CHANGELOG.md` | 法律：保留；建议顶部加 fork 横幅（e7 源码地址 + "Powered by Stoat"） | 改 README 头部 | S |
| S15 | e7 自己的代码（systembot 文案） | `stoat/crates/services/e7/src/systembot.rs:13`（"e7 管家"）、`:117`（问候语）；`stoat/crates/services/rooms/` | 干净：没有 Stoat 文案、没有 stoat.chat 链接（`rooms/` 下 grep 为空） | 不动 | — |

### 1.2 `web/`（Solid 客户端）——剩余项（web-brand 在做设置页 / 首页链接 + AGPL 区块，这里不实现）

> 行号基于 e7 分支提交 `7e03d085`；web-brand 正在改 `UserSettings.tsx`、`Feedback.tsx` 和 `.po`，行号会漂移，以文件为准。
> **task-9 之后的状态**：W1、W5、W6、W7、W9、W10、W11、W12、W14、W17、W19、W20、W21 已完成，W15 已 env 化（默认值未变）；W4/W8 由 web-brand 完成（task-7）。仍待办：W2（官方主机列表里的默认值已改为同源，`STOAT_HOST` 仅用于识别官方域名——可视为完成）、W3、W16、W23、W22（品牌资源）、W24（.po 品牌 token）。详见 §5.1。

| # | 是什么 | 在哪 | 为什么要紧 | 怎么解 | 工作量 | 优先级 |
|---|---|---|---|---|---|---|
| W1 | 无配置时的默认 `baseURL = https://stoat.chat/api`、`ws = wss://stoat.chat/events` | `web/packages/client/src/lib/Client.ts:236,427` | 错误外链：配置缺失时客户端**真的会去连官方实例** | **代码替换**：默认值改成构建期 `VITE_API_URL` / 抛错 | S | P1 |
| W2 | `STOAT_HOST = "stoat.chat"`、`STOAT_API`、`isStoatOfficialAPI()` 决定 `instance.isStoat`（首页 Lounge、加载页状态查询） | `web/packages/client/components/common/lib/env.ts:1-49`；用点：`web/packages/client/components/instance/Instance.ts:62`、`web/packages/client/components/instance/index.tsx:19,78`、`web/packages/client/src/interface/Home.tsx:93-96` | 品牌：`isStoat` 为真才显示 Lounge / 用官方状态页；我们在自己的域名上为假，功能上没问题，但默认值仍指向官方 | **配置驱动**（`VITE_HOST`，deploy 已生成）+ 代码：把默认值换成 e7 的 | S | P1 |
| W3 | Android 提示只在 `*.stoat.chat` / `stoat.chat` 主机显示 | `web/packages/client/src/AndroidNag.tsx:26-27` | 品牌：域名判断写死；我们永远不显示（可接受），但语义是"官方主机" | **代码替换**：按 `VITE_HOST` 判断或删掉 | S | P2 |
| W4 | 首页：Lounge 判断 + "Donate" 按钮 `ko-fi.com/stoatchat` | `web/packages/client/src/interface/Home.tsx:93-96,175` | **法律**：用我们的产品替 Stoat 募捐 | web-brand 处理中（首页链接） | S | P0 |
| W5 | 反馈页三个链接全是 `github.com/orgs/stoatchat` / `for-web/issues` | `web/packages/client/components/app/interface/settings/user/Feedback.tsx:43,58,71` | 错误外链：用户去上游提我们的 bug | **代码替换**：指向自己的 issue 地址（env）或删页 | S | P1 |
| W6 | 翻译链接 `translate.stoat.chat/projects/revolt/` | `web/packages/client/components/app/interface/settings/user/Language.tsx:200` | 品牌/错误外链 | **代码替换**：链到自己的翻译入口或删 | S | P1 |
| W7 | "创建 bot" 文档链到 `developers.stoat.chat` | `web/packages/client/components/app/interface/settings/user/bots/MyBots.tsx:63` | 错误外链：文档是别人的 API | **代码替换**：env 可配的文档 URL，默认隐藏 | S | P1 |
| W8 | 设置页 "GitHub / Donate"（`github.com/stoatchat`、ko-fi） | `web/packages/client/components/app/interface/settings/UserSettings.tsx:324,334`；法律链接区（`<Show when={config.features.legal_links}>`）读 `features.legal_links` | **法律**（同 W4）；法律链接区已配置驱动（见 §1.4 P6） | web-brand 处理中 | S | P0 |
| W9 | 桌面设置页文案："Launch **Stoat** when you log in"、"**Stoat** will start in the system tray"、"Instead of closing, **Stoat** will hide"、"Let **Stoat** use its own custom titlebar"、"Rep **Stoat** using Discord rich presence"、"**Stoat for Desktop**" + Version 卡 | `web/packages/client/components/app/interface/settings/user/Native.tsx:130,140,146,152,159,183` | 品牌；Version 卡是客户端**最显眼的 About 面**——AGPL §13 的署名 + 源码链接应放这里 | **代码替换**：文案换 e7；Version 卡改读 `window.native.brand`（桌面已通过 preload 暴露：`name`、`attributionLine`="Powered by Stoat · AGPL-3.0"、`license`、`sourceUrl`、`upstreamSourceUrl`、`thirdPartyNotice`；浏览器里为 `undefined` 需兜底）；Discord RPC 开关在没配 `E7_DISCORD_APP_ID` 时应隐藏或禁用 | S | P1 |
| W10 | 登录页底部：`stoat.chat/terms`、`/privacy`、`support.stoat.chat`、`github.com/stoatchat`、`bsky.app/profile/stoat.chat` | `web/packages/client/components/auth/src/AuthPage.tsx:636-655` | **P0 法律 + 错误外链**：登录页展示的是 Stoat 的服务条款和隐私政策 | **代码替换**：条款/隐私读 `features.legal_links`（配置驱动，见 §1.4 P6）；社交/源码链接换我们的或删 | S | P0 |
| W11 | 桌面端推广卡：`DESKTOP_DOWNLOAD_URL = https://stoat.chat/download` | `web/packages/client/components/auth/src/AppUpsell.tsx:16` | **P0 错误外链**：会把我们的用户送去下载官方桌面端 | **代码替换**：env `VITE_DESKTOP_DOWNLOAD_URL`，未设则不渲染 | S | P0 |
| W12 | 注册流程：隐私链接 `stoat.chat/privacy`、示例邮箱 `insert@stoat.chat` | `web/packages/client/components/auth/src/flows/FlowCreate.tsx:48,137` | 法律 + 品牌 | **代码替换** | S | P1 |
| W13 | 邮箱域名 → 登录提供商映射（revolt.chat / stoat.chat） | `web/packages/client/components/auth/src/flows/MailProvider.tsx:105-107` | 中性（只是邮箱识别） | 不动 | — | — |
| W14 | 错误页 "blocked-for-spam" 链到 `support.stoat.chat` | `web/packages/client/components/i18n/errors.tsx:254` | 错误外链 | **代码替换**：链到自己的支持页 | S | P1 |
| W15 | 表情图片从 `static.stoat.chat/emoji/...` 加载 | `web/packages/client/components/markdown/emoji/UnicodeEmoji.tsx:64` | 运维 + 隐私：每个表情都向 Stoat 的 CDN 发请求（用户 IP 泄露给第三方）；CDN 一改我们就挂 | **配置驱动**：`VITE_EMOJI_URL`，生产自托管到 `/stoat-assets` 同级目录 | S | P1 |
| W16 | 站内锚点信任列表：`stoat.chat`、`beta.stoat.chat`、`old.stoat.chat`、`revolt.chat`、`app.revolt.chat` | `web/packages/client/components/markdown/plugins/anchors.tsx:50-54` | 品牌：我们的域名不在列表里，`e7://` 链接在外部打开而不是站内跳转 | **代码替换**：用 `VITE_HOST` 生成列表 | S | P2 |
| W17 | 更新日志弹窗读 `changelog.stoat.chat/v1/changelogs/latest` | `web/packages/client/components/modal/modals/Changelog.tsx:23` | 品牌：给用户看 **Stoat 的**更新日志 | **配置驱动**：`VITE_CHANGELOG_URL`，未设则不弹 | S | P1 |
| W18 | 建服务器 / 建 bot 弹窗链到 `stoat.chat/legal/community-guidelines` | `web/packages/client/components/modal/modals/CreateServer.tsx:64`、`CreateBot.tsx:62` | **P0 法律 + 错误外链**：要求用户遵守别人的社区准则 | **代码替换**：读 `features.legal_links.guidelines`，空则隐藏 | S | P0 |
| W19 | 加载页状态查询：`status.stoat.chat`、`support.stoat.chat/kb/...connection-issues`、`stoat.chat/-/status` | `web/packages/client/components/ui/components/design/LoadingScreen.tsx:12-23,94` | 品牌 + 错误外链：连接失败时让用户去看别人的状态页 | **代码替换**：全部 env 化，未设则隐藏状态区 | S | P1 |
| W20 | 浏览器标签标题 `<title>Stoat</title>` | `web/packages/client/index.html:12` | 品牌（最直观的一处） | **代码替换** | S | P1 |
| W21 | PWA manifest：`name/short_name = "Stoat"`，description "User-first open source chat platform." | `web/packages/client/vite.config.ts:62-64` | 品牌：装到桌面 / 手机上的应用名 | **代码替换**：读 `VITE_APP_NAME` 或写死 e7 | S | P1 |
| W22 | 品牌资源：wordmark、Android 图标、monochrome、icon.ico 都是 Stoat 的 | 构建回退：`web/packages/client/scripts/assets_fallback/web/`（`wordmark.svg`、`android-chrome-192x192.png`、`android-chrome-512x512.png`、`monochrome.svg`、`icon.ico`、`masking-512x512.png`）；覆盖目录 `web/packages/client/assets/`（e7 已删子模块，目录当前**不存在**，`web/packages/client/scripts/copyAssets.mjs` 会逐文件合并） | **法律**：上游 FAQ 明文"不得用 Stoat 品牌或品牌资源宣传第三方实例" | **配置驱动**：设计一套同名文件放进 `web/packages/client/assets/web/`（不必改代码） | L | P1 |
| W23 | 年龄门 IP 归属查询走 `geo.revolt.chat` | `web/packages/client/src/interface/channels/AgeGate.tsx:36` | 隐私 + 运维：用户 IP 发给第三方 | **代码替换**：env 化或改用自家接口 | S | P2 |
| W24 | i18n 目录：各语言 `.po` 的 msgstr 里带 "Stoat" | `web/packages/client/components/i18n/catalogs/`（各语言 `messages.po`） | 品牌：界面里所有翻译文本 | **代码替换**：脚本把品牌 token 替换为 e7 后重新 `lingui extract`；注意 rebase 时 `.po` 是冲突大户（见 §3） | XL | P2 |
| W25 | 包名 `stoat-for-web`、`@revolt/*` 作用域 | `web/package.json:2` | 代码标识，用户不可见 | 不动 | — | — |
| W26 | 上游 CI：`docker-build.yml`（main / `v*` → `ghcr.io/<owner>/for-web`）、`docker-pr-build.yml`、`canary-release.yml`、`production-release.yml`（Harbor secrets）、`release-please.yml`、`release-webhook.yml`（Stoat 的 webhook） | `web/.github/workflows/` | 运维：fork 上白跑、推送失败或往 Stoat 的 Harbor 推；没有自己的镜像链 | 禁用（保留 `build-and-test.yml`）；自己的 `web/.github/workflows/e7-web.yaml` 已写（push `e7` / `e7-v*` → `ghcr.io/e7play/e7/web`，运行时注入 URL，见 deployment.md §3.4） | S | P1 |

### 1.3 `desktop/`（Electron 壳）

| # | 是什么 | 在哪 | 为什么要紧 | 怎么解 | 工作量 | 状态 |
|---|---|---|---|---|---|---|
| D1 | Discord RPC：客户端 id `872068124005007420`（Stoat 的 Discord 应用）、活动文案 "stoat.chat" / "Join Stoat!" / 按钮 `https://stoat.chat/`、封面图 `largeImageKey: "qr"`（上传在别人应用里的素材） | `desktop/src/native/discordRpc.ts` | **法律**：登录别人的 Discord 应用、在我们的产品里给 Stoat 打广告；且 Discord 没开时 `login()` 的 rejection 没人 catch | ✅ **已改**：`E7_DISCORD_APP_ID` 未设 → 不连接、不报错、不重连；可选 `E7_DISCORD_STATE` / `E7_DISCORD_DETAILS` / `E7_DISCORD_URL` / `E7_DISCORD_LABEL` / `E7_DISCORD_IMAGE_KEY` / `E7_DISCORD_IMAGE_TEXT`；按钮只接受 http(s) URL；`login()` 加 catch；重连定时器可取消 | S | ✅ |
| D2 | 配置默认 `discordRpc: true` | `desktop/src/native/config.ts` | 同上（默认开启就会尝试登录） | ✅ 默认 false | S | ✅ |
| D3 | 托盘 tooltip / 菜单 "Stoat for Desktop"，"Version" 子菜单只有版本号 | `desktop/src/native/tray.ts` | 品牌 + **AGPL §13**（桌面端自己的 About 面在这里） | ✅ tooltip "e7"；菜单 "e7" → "About" 子菜单：`e7 <version>` / "Powered by Stoat · AGPL-3.0" / "Source Code"（打开 `E7_SOURCE_URL`，未设 → 上游源码）；新文件 `desktop/src/e7/brand.ts` 统一放 `APP_NAME`、`ATTRIBUTION`、`LICENSE`、`SOURCE_URL`（只接受 http(s)）、`THIRD_PARTY_NOTICE` | S | ✅ |
| D4 | 自启动项名 "Stoat"（Linux 写 `~/.config/autostart/Stoat.desktop`，macOS/Windows 登录项同名） | `desktop/src/native/autoLaunch.ts` | 品牌 | ✅ 用 `APP_NAME`（"e7"） | S | ✅ |
| D5 | `package.json`：`repository: "stoatchat/desktop"`（**不存在的仓库**，上游是 `stoatchat/for-desktop`）、没有 `license`、flatpak 脚本用上游 id `chat.stoat.StoatDesktop`（我们的 flatpak id 是 `cn.e7.desktop`） | `desktop/package.json` | 法律（元数据应标许可证）+ 错误外链 + 运维（脚本跑不了） | ✅ `license: AGPL-3.0-or-later`；`repository` → 上游真实地址（署名）；`contributors: e7`；flatpak 脚本改 `cn.e7.desktop`。fork 建好后 repository 应改为 `<owner>/desktop` | S | ✅ |
| D6 | Electron Forge 发布目标 `owner: "stoatchat", name: "for-desktop"` | `desktop/forge.config.ts:181-186`（`:39` copyright 已含 "Powered by Stoat"） | **运维 P0**：`pnpm publish` 会把我们的安装包往上游仓库传 | **代码替换**：owner/name 改成 env（`E7_RELEASE_REPO`，与 `desktop/src/main.ts` 里 `E7_UPDATE_REPO` 对齐），未设则不注册 publisher | S | ⬜ 超出本次写范围 |
| D7 | 上游 CI：release-please 用 `GH_STOAT_RELEASE_APP_ID`、release webhook 用 `STOAT_WEBHOOK_UPDATES_URL`、`multiplatform_build.yml` 的 `pnpm ci -F stoat-desktop`（包已改名 e7-desktop，过滤器失效）、AppImage 流程找 `out/Stoat-linux-x64` | `desktop/.github/workflows/`、`desktop/.github/scripts/update-metainfo.py` | 运维：fork 上会失败 / 浪费额度；没有发布链 | 禁用 Actions，只保留 lint/build；自己的发布流程另写 | S | ⬜ P1 |
| D8 | Flathub 元数据：`<id>chat.stoat.StoatDesktop</id>`、`<name>Stoat</name>`、developer "Revolt Platforms Ltd"、截图 / 发布页指向上游、homepage `stoat.chat` | `desktop/chat.stoat.StoatDesktop.metainfo.xml`、`desktop/chat.stoat.StoatDesktop.desktop` | 品牌 + 法律（开发者写成别人公司）；我们的 forge 构建不用它们（flatpak id 已是 `cn.e7.desktop`） | **代码替换**：改名为 `cn.e7.desktop.*` 并重写，或删除 | M | ⬜ P2 |
| D9 | mise 任务：`PROD_URL = https://stoat.chat/app`、`STOAT_WEB_URL`、`pnpm run -F stoat-desktop` | `desktop/.mise/tasks/dev/_default`、`desktop/.mise/tasks/build/_default` | 运维（开发工具指向官方实例；包名过滤器失效） | 改成 `E7_WEB_URL`（`desktop/src/native/window.ts` 已用）和 `e7-desktop` | S | ⬜ P2 |
| D10 | 注释里的 `stoat://`（实际协议已是 `e7`） | ✅ 已改：`desktop/src/main.ts`、`desktop/src/native/deepLink.ts`、`desktop/src/world/window.ts`；未改：`desktop/forge.config.ts:58,109`、`desktop/vite.main.config.ts:7,14`（插件名 `stoat:copy-badges`）、`desktop/src/native/badges.ts:20`（引用该插件名） | 化妆 | 顺手 | S | 🟡 |
| D11 | PulseAudio 虚拟设备名 `stoat-virtual-sink` / `stoat-virtual-source` | `desktop/src/constants.ts:1-2` | 品牌：系统音量混合器里可见；改名会改变设备标识（旧配置失效） | **代码替换**：`e7-virtual-*`，发布说明里提一句 | S | ⬜ P2 |
| D12 | `flake.nix` 描述 "Stoat for Desktop Development shell"、README 全是上游内容 | `desktop/flake.nix:2`、`desktop/README.md` | 品牌；README 应加 fork 横幅 | 改文案 | S | ⬜ P2 |
| D13 | `desktop/strings.ts` 是**空文件**（上游遗留占位，从未被引用） | `desktop/strings.ts` | 无品牌内容 | 不动（或删） | — | — |
| D14 | 协议名 / 桌面名 / 通知 AUMID 已是 e7 | `desktop/src/native/deepLink.ts:10`（PROTOCOL）、`desktop/src/main.ts:65,128`、`desktop/forge.config.ts:16-21,44,110` | 已解耦 | 不动 | — | ✅ |
| D15 | 更新源已 env 化：`E7_UPDATE_REPO` 未设则**不**启用自动更新 | `desktop/src/main.ts:71-79` | 运维：不会去上游仓库拉更新 | 不动；文档写明 | — | ✅ |

### 1.4 `deploy/`（self-hosted 编排）

| # | 是什么 | 在哪 | 为什么要紧 | 怎么解 | 工作量 | 优先级 |
|---|---|---|---|---|---|---|
| P1 | **生产 compose 用上游官方镜像**：`ghcr.io/stoatchat/{api,events,file-server,proxy,gifbox,crond,pushd,voice-ingress}:v0.16.5`、`for-web:7e46da7` | `deploy/compose.yml:94-239` | **运维 P0**：照 README 用 `compose.yml` 起的是没有 e7 代码的官方服务（无 rooms / e7 路由）；`deploy/docker-compose.local.yml:123-210` 才用 `e7/*:local` | **配置驱动**：compose 用变量指定镜像前缀（如 `E7_REGISTRY`，默认我们的 ghcr 命名空间），镜像由 CI 从 stoat/ 的 e7 分支构建（`stoat/Dockerfile` 多阶段可用）或 `deploy/build-api.sh` 手工推。`livekit-server` 镜像未改，可继续用上游。**已落地**：生产用 `docker-compose.prod.yml` / `docker-compose.dokploy.yml`（`${E7_IMAGE_PREFIX}/<svc>:${E7_IMAGE_TAG}`，`.env.production.example` 默认 `ghcr.io/e7play/e7`），镜像由 GitHub Actions 出（deployment.md §3.4）；上游 `compose.yml` 本身未改，仍指向官方镜像——别用它起生产 | M | P0 |
| P2 | compose 项目名 `name: stoat`（容器名 `stoat-api-1`）、网络别名 `STOAT_DOMAIN`（默认 `caddy`）、`deploy/.env` 的 `STOAT_DOMAIN=` | `deploy/compose.yml:1,78`、`deploy/docker-compose.local.yml:96`、`deploy/.env`、`deploy/generate_config.sh:115-118` | 运维：只是名字；改了要重建容器 | **配置驱动**：`name: e7`；变量名保留（generate_config.sh 写它） | S | P2 |
| P3 | Caddy：`/.well-known/stoat`（实例发现文件，**协议约定**，客户端写死取这个路径）、`/stoat-assets/`（品牌资源目录，客户端按 `features.assets` 取） | `deploy/Caddyfile:2-9,61-70`、`deploy/Caddyfile.local:2-9,61-70`（另有 `/runtime` 是 e7 自己的） | 发现路径**不能改**（客户端 `env.ts` 读 `/.well-known/stoat`）；`/stoat-assets` 只是 URL 名字 | **配置驱动**：`/stoat-assets` → `/assets` 需同时改 Caddy 和 `Revolt.toml [features] assets`（`deploy/generate_config.sh:230`、`deploy/Revolt.toml:14`）；不改也行 | S | P2 |
| P4 | 品牌资源目录是 **Stoat 的 whitelabel-assets 子模块**（AGPL，上游明确"给 self-hoster 用"，但内容是 Stoat 的 wordmark / 图标 / 徽章 / 音效） | `deploy/assets/`（子模块，`deploy/.gitmodules` 指向 `stoatchat/whitelabel-assets`），挂到 Caddy `/stoat-assets` | **法律**：我们域名的 `/stoat-assets` 正在对外提供 Stoat 的 logo（W22 同源） | **代码替换**：`git submodule deinit -f assets`，把自有资源提交到 `deploy/assets/`（文件名保持，客户端零改动） | L（同 W22 的设计） | P1 |
| P5 | 发现文件 `stoat.json` | `deploy/stoat.json`、`deploy/generate_config.sh:212` | 文件名是协议约定 | 不动 | — | — |
| P6 | `Revolt.toml` 没有 `[features.legal_links]` → 条款 / 隐私 / 准则为空 | `deploy/Revolt.toml`（本地）、`deploy/generate_config.sh` 不生成；默认值在 `stoat/crates/core/config/Revolt.toml` 末尾 `[features.legal_links]`；后端经 `stoat/crates/delta/src/routes/root.rs:246-249` 下发，前端 `web/packages/client/components/app/interface/settings/UserSettings.tsx` 的 `legal_links` 区消费 | **法律**：空值时设置页不显示，但登录页 / 弹窗仍硬编码 stoat.chat 的条款（W10/W18） | **配置驱动**：写自己的三个 URL；配合 W10/W18 让前端读它 | S | P0 |
| P7 | SMTP 未配置（邮箱验证关闭） | `deploy/Revolt.toml` 无 `[api.smtp]` | 运维 + 法律（启用时见 S3/S7） | **配置驱动** | S | P1 |
| P8 | `generate_config.sh` 提示文案 "your Stoat instance"、"Configuring Stoat with hostname" | `deploy/generate_config.sh:52-68,101` | 化妆 | 改文案 | S | P2 |
| P9 | 上游 README / Guides / secrets 模板（含 `developers.stoat.chat/faq`） | `deploy/README.md:50`、`deploy/Guides.md`、`deploy/secrets.env.example` | 法律：保留；加 fork 横幅 | 改头部 | S | P2 |
| P10 | 上游 org 工具：issue 分拣、PR 标题校验 | `deploy/.github/workflows/triage_issue.yml`、`deploy/.github/workflows/validate-pr-title.yml` | 运维 | 禁用 | S | P2 |
| P11 | e7 自己的文件（headscale、runtime、smoke 脚本、`e7.env`） | `deploy/headscale/`、`deploy/runtime/`、`deploy/e7.env`、`deploy/Dockerfile.local`、`deploy/build-local-images.sh` | 干净 | 不动 | — | — |

### 1.5 外层仓库（`e7/`：README、docs、scripts）

| # | 是什么 | 在哪 | 为什么要紧 | 怎么解 | 工作量 |
|---|---|---|---|---|---|
| O1 | 许可提醒只有一句，没有源码地址、没有 "Powered by Stoat" 声明、没有第三方实例声明 | `README.md:105`（§许可证提醒） | **法律**（AGPL §13 + 上游 FAQ） | fork 建好后加"源码"一节：四个 fork + 外层仓库地址、"Powered by Stoat"、"第三方实例，与 Stoat 团队无关" | S |
| O2 | 外层仓库里有两份**过期的 web 文件副本**：`src/interface/channels/MeshBridge.tsx`、`src/interface/settings/mesh/MeshSettings.tsx`（与 `web/packages/client/src/interface/` 下的正式版本不同，提交 8921a6a 带入） | `src/interface/` | 运维：误导搜索 / 改错文件 | 删除（lead 决定） | S |
| O3 | 同步脚本只会 rebase，没有验证 / 记录 | `scripts/sync-upstreams.sh`、`scripts/add-origins.sh` | 运维：见 §3 | 按 §3 补验证步骤与同步日志 | M |
| O4 | docs 里没有 stoat.chat 外链（`docs/` 下 grep 只命中 README 的上游仓库地址） | `docs/` | 已干净 | — | — |

---

## 2. AGPL-3.0 合规清单（运行修改版实例）

依据：AGPL-3.0 §5（修改声明）、§6（随二进制提供源码）、§7（不追加限制）、§13（网络交互须提供对应源码）；上游 FAQ 对第三方实例的要求（正确署名；修改并上线须公开源码；不得让人觉得与 Stoat 有关联；不得用 Stoat 品牌宣传；自定义客户端要提示风险）。

| # | 要求 | 现状 | 动作 | 优先级 |
|---|---|---|---|---|
| A1 | 保留 LICENSE 和版权声明 | ✅ 四个仓库的 `LICENSE` 都在且未改（`stoat/LICENSE`、`web/LICENSE`、`desktop/LICENSE`、`deploy/LICENSE`）；`Cargo.toml` authors、`desktop/package.json` author 未删 | rebase 时不要碰 | — |
| A2 | 修改过的文件带"显著声明 + 日期"（§5a） | 🟡 多数改动有 `// e7:` 注释，但没有日期 / 上游 sha | P2：写个脚本给 e7 改过的上游文件加统一头注释 `// e7: modified from stoatchat/<repo>@<sha> on <date>` | P2 |
| A3 | 整体仍以 AGPL 授权（§5b），元数据标许可证 | ✅ e7 crate（`stoat/crates/services/e7/Cargo.toml`）和 `desktop/package.json` 已标 `AGPL-3.0-or-later` | 不再另立条款 | ✅ |
| A4 | 显著署名 "Powered by Stoat" | 🟡 桌面托盘 About（本次 ✅）、Squirrel 安装包 copyright（`desktop/forge.config.ts:39` ✅）；web 设置 About、登录页、README、部署文档 ⬜ | web-brand：`Native.tsx` Version 卡读 `window.native.brand.attributionLine`；README O1 | P0/P1 |
| A5 | 向网络用户提供**对应源码**（§13）：四仓库 + e7 crate + 外层仓库（构建 / 部署脚本属于 Installation Information） | ⬜ 源码未公开；`E7_SOURCE_URL` 机制已就位（桌面默认指上游源码） | ① 在 GitHub 建 fork（`scripts/add-origins.sh <owner>`），推 `main` + `e7`；② 外层仓库也公开；③ 每个发布 tag = 一个 commit，构建时注入 `E7_SOURCE_URL=<仓库地址>/tree/<tag>`；④ 桌面 / 网页 About 显示该链接 | **P0** |
| A6 | 不得对用户追加 AGPL 之外的限制（§7） | ⬜ 还没有服务条款 | 写条款时不要禁止反向工程 / 再分发客户端等 AGPL 授予的权利 | P1 |
| A7 | 不得显得与 Stoat / stoat.chat 有关联 | 🟡 桌面已改；web 品牌字符串、Stoat logo（W22/P4）、邮件落款（S3）未改 | 完成 §4 的 P0/P1 | P0 |
| A8 | 不得用 Stoat 品牌或品牌资源**宣传** e7 | 🟡 域名 / 产品名 "e7" 干净；但 PWA 图标、wordmark、`/stoat-assets` 仍是 Stoat 素材 | 换资源（W22/P4）后再对外宣传 | P1 |
| A9 | 自定义客户端要提示风险（上游 FAQ） | 🟡 `desktop/src/e7/brand.ts` 有 `THIRD_PARTY_NOTICE`；⬜ 未在界面显示 | web About 卡显示一行"第三方构建，与 Stoat 团队无关" | P2 |
| A10 | 第三方实例的邮件不带 Stoat 公司落款 | ✅ 当前 `production=false` → whitelabel 模板 | 启用 SMTP 前确认（S2/S3）；之后做模板配置化 | P0（门槛）/ P2（改进） |
| A11 | 分发的二进制附许可证文本 | 🟡 electron-forge 打包会带 `node_modules` 的 LICENSE；安装包内没有我们自己的 LICENSE 副本 | `forge.config.ts` `extraResource` 加 `LICENSE`；Windows 安装器 Squirrel 的 about 对话框 | P2 |
| A12 | 依赖许可证审计 | 🟡 `stoat/deny.toml`（cargo-deny）存在；web / desktop 没跑过 | 发布前各跑一次 `cargo deny check` / `pnpm licenses list` | P2 |

---

## 3. 上游同步策略

分支模型**（已在 `README.md`）：每个仓库 `main` = 上游镜像（只 fast-forward），`e7` = 集成分支；每月把 `e7` rebase 到 `main`。当前基线：stoat `main=7d6ee0f8`（e7 领先 23 提交）、web `07aa37bd`（44）、desktop `3cda890`（15）、deploy `0c740a7`（23）——2026-12-08；同步日志见 [upstream-sync.md](upstream-sync.md)。

### 3.1 隔离规则（减少冲突面）

| 仓库 | e7 新代码放哪（新增文件，零冲突） | 已经碰到的上游文件（冲突热点，按需改、小 commit） |
|---|---|---|
| stoat | `stoat/crates/services/e7/`、`stoat/crates/services/rooms/` | `stoat/Cargo.toml`、`stoat/Cargo.lock`、`stoat/crates/core/config/Revolt.toml`（ratelimit 桶）、`stoat/crates/core/models/src/v0/users.rs`、`stoat/crates/core/result/src/`（lib/rocket/axum）、`stoat/crates/delta/src/main.rs`、`stoat/crates/delta/src/routes/`（bots、onboard、users 下的保留名 / systembot 改动）、`stoat/crates/delta/src/util/ratelimits.rs` |
| web | `web/packages/client/src/interface/` 下的新文件（`channels/MeshBridge.tsx`、`channels/MeshBadge.tsx`、`channels/CopyIpButton.tsx`、`settings/mesh/MeshSettings.tsx`）、`web/packages/client/components/app/interface/settings/channel/Mesh.tsx` | `.gitmodules`、`package.json`、`pnpm-workspace.yaml`、`patches/`、`ChannelSettings.tsx`、`UserSettings.tsx`、`user/Native.tsx`、`NotificationsController.ts`、`modal/`（modals、types、CreateChannel）、`EmojiPicker.tsx`、`texteditor/codeMirrorAutoComplete*.ts`、`utils/autoComplete.ts`、`ChannelHeader.tsx`、`ChannelPage.tsx`、`text/`（Composition、MemberSidebar）、`ServerSidebar.tsx`、**全部 `.po`** |
| desktop | `desktop/src/native/rooms.ts`、`desktop/src/e7/`（本次新建：`brand.ts`） | `desktop/forge.config.ts`、`desktop/package.json`、`desktop/src/main.ts`、`desktop/src/native/`（deepLink、window、tray、autoLaunch、config、discordRpc）、`desktop/src/world/window.ts`、`desktop/.gitmodules`（e7 已删除，品牌资产子模块）、`desktop/assets/` |
| deploy | 全部为新文件（`Caddyfile.local`、`docker-compose.local.yml`、`Dockerfile.local`、`headscale/`、`runtime/`、smoke 脚本） | `deploy/Caddyfile`（加了一段注释）、`deploy/compose.yml`（headscale 服务）、`deploy/.gitignore` |

原则：**能用配置解决的不要 fork 组件**——主机名、法律链接、资源 URL、桌面端全部用 env（`E7_WEB_URL`、`E7_UPDATE_REPO`、`E7_DISCORD_*`、`E7_SOURCE_URL`）、后端用 `Revolt.toml` / `E7_*`（见 `README.md` 的 e7.env 表）。品牌字符串尽量集中到一个文件（桌面已做：`desktop/src/e7/brand.ts`；web 建议同样建一个 e7 品牌模块），rebase 时只改一处。

### 3.2 每月流程

1. `scripts/sync-upstreams.sh`：四个仓库 `fetch upstream`，`main` 快进；看 `git log main` 了解上游改了什么（重点：`stoat/crates/core/config/Revolt.toml`、`web/packages/client/components/app/interface/settings/`、`desktop/src/native/`）。
2. 打标签：`git -C <repo> tag pre-rebase-$(date +%Y-%m) e7`，出问题可回退。
3. `git config rerere.enabled true`（一次性），然后 `scripts/sync-upstreams.sh --rebase`。
4. 冲突处理顺序：① `Cargo.lock` / `pnpm-lock.yaml` → 取上游再重新生成；② `.po` → 取上游，然后重新 `npx lingui extract && npx lingui compile --typescript`（README 步骤 2）；③ 真正的代码冲突逐个解，解完把该文件从热点列表里挪走（挪进 e7 专属目录）。
5. 验证：`cd stoat && cargo build --locked --release`（+ `cargo clippy`）；`cd web/packages/client && npx tsc --noEmit` + `vite build`；`cd desktop && npx tsc --noEmit -p tsconfig.json` + `pnpm lint`；`deploy/smoke.mjs`、`deploy/smoke-mesh.mjs`、`deploy/smoke-headscale.mjs`。
6. `git push --force-with-lease origin e7`；重建镜像 / 安装包；在 `docs/` 记一条同步日志（日期、上游 sha、冲突文件、解决办法）。

---

## 4. 路线图

**P0（法律 + 错误外链 + 跑错二进制）——上线前必须全部完成**

- 桌面 Discord RPC 默认关、可配置（D1/D2）✅；桌面署名面（D3）✅；`desktop/package.json` 元数据（D5）✅。
- `deploy/compose.yml` 镜像指向自己的 registry（§1.4 P1）；`desktop/forge.config.ts` publisher 改成自己的仓库（D6）。
- web：登录页条款 / 社交 / 源码链接（W10）、桌面端推广下载链接（W11）、建服 / 建 bot 的社区准则链接（W18）、首页与设置页的 ko-fi / GitHub（W4/W8）；`Revolt.toml` 填 `features.legal_links`（§1.4 P6）。
- 邮件：启用 SMTP 前确认 `production=false`（S2/S3），发件人用自己域名（S7）。
- 发布源码：四个 fork + 外层仓库公开（A5）；README 加源码 / 署名 / 第三方声明（O1）；`E7_SOURCE_URL` 注入构建。
- 删除外层仓库的过期 web 副本（O2）。

**P1（品牌字符串、更新源、Discord RPC 配置、stoat.chat 默认值）**

- web：桌面设置页文案 + About 卡读 `window.native.brand`（W9）、默认 API/WS（W1/W2）、反馈 / 翻译 / 文档链接（W5–W7）、注册流程链接（W12）、错误页支持链接（W14）、changelog 端点（W17）、加载页状态页（W19）、`<title>` 与 PWA manifest（W20/W21）、表情 CDN（W15）。
- 品牌资源：web 回退 / 覆盖目录（W22）与 `deploy/assets/`（§1.4 P4）换成自有素材——两处同一套文件。
- fork 上的上游 CI 禁用 / 裁剪（S13、D7、W26）——stoat / web 的替代 CI 已写（`e7-images.yaml`、`e7-web.yaml`，见 deployment.md §3.4），剩下的在 GitHub 上 Disable；`desktop/forge.config.ts` 注释里的 `stoat://`（D10）。
- 后端：Swagger 元数据 env 化或关闭（S4）、January UA（S10）、e7 crate 补 repository（S12）。
- 桌面：Discord RPC 开关在未配置时隐藏（配合 W9）。

**P2（化妆、i18n、资源细节）**

- `.po` 品牌 token 替换脚本（W24）；PulseAudio 设备名（D11）；Flathub 元数据（D8）；mise 任务（D9）；`flake.nix` / README 横幅（D12、S14、§1.4 P9）；compose 项目名与 `/stoat-assets` 路径（§1.4 P2/P3）；`generate_config.sh` 文案（§1.4 P8）；上游 org workflows（§1.4 P10）；autumn 日志（S11）；邮件模板配置化（S3 改进）、修改声明头注释（A2）、安装包附 LICENSE（A11）、依赖审计（A12）、第三方构建提示（A9）；Android 提示 / 锚点列表 / 年龄门（W3/W16/W23）。

---

## 5. 已落地的改动

### 5.1 task-9：web + deploy（P0/P1 去耦）

后端（`stoat/crates/services/e7/src/commands.rs`、`config.rs`）：`/links` 新增 `terms` / `privacy` / `support` / `legal` / `download` 五个键（别名 `tos`、`help`、`guidelines`、`rules`、`desktop`），`GET /e7/config` 原样下发，未设置的键不下发。管理员：`/links set terms <url>` 等。

前端（全部读 `src/interface/E7Config.ts` 的 `e7Link()`，未配置即隐藏，不再出现任何 stoat.chat 硬编码）：

| 文件 | 改动 |
|---|---|
| `web/packages/client/components/auth/src/AuthPage.tsx` | 页脚 Terms / Privacy / Help 读 `links.terms/privacy/support`；GitHub 图标改指 `links.source`；Bluesky 删除；"New to Stoat?" → `New to {brand}?` |
| `web/packages/client/components/auth/src/flows/FlowConfirmReset.tsx` | "your Stoat account" → `your {brand} account` |
| `web/packages/client/components/auth/src/flows/FlowCreate.tsx` | "Join Stoat" → `Join {brand}`；隐私提示读 `links.privacy`（配置了才显示提示）；dev mock 邮箱去品牌 |
| `web/packages/client/components/auth/src/AppUpsell.tsx` | 桌面端推广只在 `links.download` 配置时出现并指向它；标题用 `brand.name` |
| `web/packages/client/components/modal/modals/GuidelinesNotice.tsx`（新）+ `CreateServer.tsx` / `CreateBot.tsx` | 社区准则链接读 `links.legal`，未配置整句省略 |
| `web/packages/client/components/i18n/errors.tsx` | "blocked-for-spam" 支持链接读 `links.support`，未配置给无链接文案 |
| `web/packages/client/components/app/interface/settings/user/Native.tsx` | 五处 "Stoat" 文案 → `{brand}`；Discord RPC 文案中性化；About 卡：`<brand> for Desktop <version>`、"Powered by Stoat · AGPL-3.0"（来自 `window.native.brand`）、Source Code（`links.source` 或桌面 `E7_SOURCE_URL`） |
| `web/packages/client/components/app/interface/settings/UserSettings.tsx` | "Stoat for Desktop" 行 → `window.native.brand?.name ?? brand`；法律链接区改读 `links.terms/privacy/legal`；"What's New" 无 changelog 源时隐藏 |
| `web/packages/client/components/app/interface/settings/_layout/Sidebar.tsx` | 分类标题不再强制大写（"E7 Play" 原样显示） |
| `web/packages/client/src/lib/Client.ts`、`components/common/lib/env.ts` | 默认 API/WS 改为页面同源（`<origin>/api`、`<origin>/events`），不再回退到 stoat.chat |
| `web/packages/client/components/modal/modals/Changelog.tsx` | `VITE_CHANGELOG_URL`，未设不请求 |
| `web/packages/client/components/ui/components/design/LoadingScreen.tsx` | `VITE_STATUS_PAGE_URL` / `VITE_STATUS_API_URL` / `VITE_TROUBLESHOOTING_URL`，无 URL 不显示按钮 |
| `web/packages/client/components/markdown/emoji/UnicodeEmoji.tsx` | `VITE_EMOJI_CDN`（默认仍是 static.stoat.chat，自托管表情包后切换） |
| `web/packages/client/components/app/interface/settings/user/Language.tsx`、`bots/MyBots.tsx` | 翻译链接 `VITE_TRANSLATE_URL`、开发文档 `VITE_DEVELOPER_DOCS_URL`，未设隐藏；"bots on Stoat" → "on this platform" |
| `web/packages/client/index.html`、`vite.config.ts` | `<title>` 与 PWA manifest 名称 "E7 Play" |
| `web/packages/client/components/i18n/catalogs/{zh-Hans,zh-Hant}/messages.po` | 20 条新文案补齐（简体填写、繁体镜像） |
| `deploy/Revolt.toml` | `[features.legal_links]` 留空（无页面）；注意该文件被 gitignore，生产由 `generate_config.sh` 生成——它**不**输出这段，需手工补或由 `/links set` 提供（本任务不改 generate_config.sh） |
| `deploy/pw-mesh-switch.mjs` | 场景 7 标题检查改为原样；新增场景 8：未登录页零 stoat.chat / upstream 链接、法律页脚隐藏、`/e7/config` 形状 |

### 5.2 task-8：桌面

| 文件 | 改动 |
|---|---|
| `desktop/src/e7/brand.ts`（新） | `APP_NAME="e7"`、`LICENSE`、`ATTRIBUTION="Powered by Stoat"`、`ATTRIBUTION_LINE="Powered by Stoat · AGPL-3.0"`、`SOURCE_URL`（`E7_SOURCE_URL`，仅 http(s)，未设 → `https://github.com/stoatchat/for-desktop`）、`UPSTREAM_SOURCE_URL`、`THIRD_PARTY_NOTICE`、导出 `brand` 对象 |
| `desktop/src/native/discordRpc.ts` | 见 D1：`E7_DISCORD_APP_ID` 未设 → 不连接；`login()` 加 catch；重连定时器可取消且 `unref`；`generation` 防止旧客户端回调 |
| `desktop/src/native/config.ts` | `discordRpc` 默认 `false` |
| `desktop/src/native/tray.ts` | tooltip / 菜单名用 `APP_NAME`；"About" 子菜单：版本、"Powered by Stoat · AGPL-3.0"、"Source Code" |
| `desktop/src/native/autoLaunch.ts` | 自启动项名 `APP_NAME` |
| `desktop/src/world/window.ts` | `window.native.brand` 暴露给渲染进程（web About 卡可用） |
| `desktop/src/main.ts`、`desktop/src/native/deepLink.ts` | 注释 `stoat://` → `e7://` |
| `desktop/package.json` | `license`、`repository`（上游真实地址，署名）、`contributors`、flatpak 脚本 id |

桌面运行时 env 一览（写进部署 / 打包文档）：`E7_WEB_URL`（已存在）、`E7_UPDATE_REPO`（已存在）、`E7_SOURCE_URL`（新）、`E7_DISCORD_APP_ID` + 可选 `E7_DISCORD_STATE` / `E7_DISCORD_DETAILS` / `E7_DISCORD_URL` / `E7_DISCORD_LABEL` / `E7_DISCORD_IMAGE_KEY` / `E7_DISCORD_IMAGE_TEXT`（新）。

验证：`cd desktop && npx tsc --noEmit -p tsconfig.json` → 0 错误；`eslint` 对改动文件 0 警告；prettier 已格式化改动文件（`desktop/src/native/rooms.ts`、`desktop/src/native/window.ts` 的格式警告是上游遗留，未动）。安装包未重建（lead 负责）。

## 6. 补充（2026-12-06）

- 桌面端自动更新经过第三方公共服务 https://update.electronjs.org（要求仓库公开、tag 为纯 SemVer、Release 带 RELEASES+nupkg）；长期方案是自托管静态 RELEASES feed（electron-updater 或 Squirrel 的 --remoteReleasesUrl）。

## 7. 2026-12-08 更新（去耦第二轮）

前提：五个仓库已公开（`github.com/e7play/{e7,stoatchat,for-web,for-desktop,self-hosted}`）。本轮把 §0 表里除品牌资源（#9 / W22 / P4，需设计）之外的全部 ⬜ / 🟡 项做掉，并补上文档漏掉的几处。

| 仓库 | 改动 | 对应项 |
|---|---|---|
| stoat | 新增 `crates/core/database/templates/e7/`（verify / reset / reset-existing / deletion / suspension，HTML + 文本，Handlebars 变量 `brand` / `brand_support_url` / `brand_source_url` / `brand_guidelines_url`）；`util/email.rs` 加 `EmailBrand` + `set_email_brand()`，`email_templates()` 在 `production` 分支**之前**走 e7 模板，`send_email()` 注入品牌变量；`revolt_e7::config::init_email_brand()` 在 delta 启动和每次 `/links set` 时刷新 | S2 / S3 / A10 |
| stoat | `delta/src/routes/mod.rs` Swagger 元数据全部 env 化（`E7_BRAND_NAME` 默认 E7 Play、`E7_BRAND_LOGO_URL` / `E7_APP_URL` / `E7_CONTACT_EMAIL` / `E7_TERMS_URL` / `E7_DEVELOPER_DOCS_URL` 留空即省略、`E7_API_SERVER_URL` 默认 `/`）；license 链接保留上游（署名） | S4 |
| stoat | January UA → `January/2.0; e7; +https://github.com/e7play/stoatchat`；autumn 日志；`e7` / `rooms` crate 补 `repository` / `authors`；README 加 fork 横幅；删除 14 个上游 workflow（留 `rust.yaml`、`e7-images.yaml`） | S10 / S11 / S12 / S14 / S13 |
| web | 源码里的品牌字串改读 `brandName()`：Discover、New to（消息上的新用户提示）、signed out、通知权限错误、Gifbox 说明、角色预览 "{brand} rocks!"；徽章文案去 Stoat（Founder / Developer / Donated / Helped translate）；"Uncaught error"、"Couldn't fetch configuration" 中性化。`lingui extract` 后 zh-Hans / zh-Hant 各补 12 条（繁体为正式翻译，非镜像）；其它语言对新 msgid 回落英文。**保留**："Powered by Stoat"、"© Stoat contributors"、"第三方构建，不由 Stoat 团队提供"、Lounge / Android 文案（只在 stoat.chat 显示） | W24 |
| web | 年龄门：`VITE_GEO_URL` 未设 → 不查询、不拦截（不再请求 `geo.revolt.chat`）；`docker/inject.js` + `Dockerfile` + prod / dokploy compose 新增 `VITE_EMOJI_CDN` / `VITE_GEO_URL` / `VITE_GIFBOX_SITE_URL` 的运行时注入 | W23 / W15（注入链，默认值未换） |
| web | **新发现 W27**：Gifbox 菜单 "Open in Gifbox / Report GIF / Copy link" 和两个 "Upload to Gifbox" 按钮硬编码 `gifbox.me`（上游站点，我们的 GIF id 在那里不存在），Gifbox 管理面板链到 `admin.gifbox.me`。改为只在 `VITE_GIFBOX_SITE_URL` 配置时显示；删除 `GIFBOX_ADMIN_URL`。保留：`parseGifboxUrl`（识别别人贴的 gifbox.me 链接，属互操作）、`Instance.ts` 的 `rpc.gifbox.me` 默认值（compose 已注入 `VITE_DEV_GIFBOX_URL`） | W27 |
| web | **新发现**：四个右键菜单的 "Admin Panel" 入口链到 `admin.stoatinternal.com`（Stoat 内部面板，带我们的 id）——删除入口、`advanced:admin_panel` 设置键和开关；Web Push 标题回退 "Stoat" → "New message"；删除 `DESKTOP_DOWNLOAD_URL` / `Client.ts` 的 stoat.chat 回退；删除 11 个上游 workflow（留 `build-and-test.yml`、`e7-web.yaml`）；README 横幅 | — / W11 / W1 / W26 |
| desktop | CI 烧入 `E7_SOURCE_URL`（仓库变量，默认 `https://github.com/<owner>/<repo>/tree/<sha>`）→ `vite.main.config.ts` define `__E7_SOURCE_URL__` → `brand.ts` 运行时 env 优先、其次烧入值、最后上游；校验步骤同步；`extraResource: ["LICENSE"]`；PulseAudio 节点 `e7-virtual-*`；Flathub 元数据、`.github/build`、`.github/scripts`、`.mise/tasks/assets`（引用已删的子模块）、8 个上游 workflow 删除；mise 任务改 `e7-desktop` / `E7_DEV_SERVER_URL`；`package.json` repository → fork；`stoat://` 注释、`e7:copy-badges` 插件名；flake 描述；README 横幅 | #1 / A4 / A11 / D5 / D7–D12 |
| deploy | `generate_config.sh` 输出 `[features.legal_links]`（空）并去 "your Stoat instance"；`compose.yml` 项目名 `e7`；`secrets.env.example`、README / Guides 横幅；删除 2 个 org workflow；`.env.production.example` 记录三个新的 VITE 变量 | P2 / P6 / P8 / P9 / P10 |
| 外层 | README "源码、署名与许可证" 节；`scripts/sync-upstreams.sh` 重写（rebase 前打 tag、rerere、结束后打印验证清单）；新增 [upstream-sync.md](upstream-sync.md)（冲突热点顺序 + 日志） | O1 / O3 |

验证：`cargo check -p revolt-delta -p revolt-january -p revolt-autumn -p revolt-database` 通过；`cargo test -p revolt-rooms --lib` 12/12、`-p revolt-e7 --lib` 6/6（**两个 -p 一起跑会让 headscale.rs 的两条 JSON 键序断言失败**——serde_json 的 preserve_order 被 e7 的依赖统一打开；按仓库分别跑即过，断言本身可改成顺序无关）；web `tsc --noEmit` 0 错误、eslint 0 错误；desktop `tsc` 0 错误；`docker compose -f docker-compose.prod.yml config` 通过。

**仍待办**：#9 / W22 / P4 品牌资源（设计）；W15 表情包自托管（资源，注入链已就位）；W3（Android 提示按 stoat.chat 判断，永不显示，可接受）；W16（`anchors.tsx` 的 `root` 已含本站 origin，实际无需改）；A2 修改声明头注释、A12 依赖审计（未做）；`stoat/.github/workflows/rust.yaml` 在 GitHub 上 Disable；`Instance.ts` 的 `rpc.gifbox.me` 默认值。

**i18n 补全（同日晚些时候）**：zh-Hans 补齐 177 条空翻译（沿用既有术语：服务器 / 频道 / 静音 / 拒听 / 封禁 / 倒计时 / 成人内容 / 身份组）；zh-Hant 以补全后的 zh-Hans 为底，用 OpenCC `s2twp`（台湾用语：伺服器、網路、使用者、資料、登入…）生成 671 条并把 92 条原本是简体镜像的条目转成繁体，再手工修正 OpenCC 的几处怪癖（賬號→帳號、賬戶→帳戶、例項→實例，22 条）；上游既有的 284 条繁体翻译原样保留。顺带修了上游 ar / ca / sq / sv 四个目录里 6 条 ICU 复数语法错误（关键词被翻译成阿拉伯语 / 阿尔巴尼亚语 / 瑞典语、`{0]` 笔误），现在 `lingui compile` 对全部语言零报错。`lingui extract --clean` 已清掉各目录的 obsolete 条目（含我们替换掉的 "Stoat" 文案）。结果：zh-Hans / zh-Hant 各 1047 条、0 缺失。其它语言对 12 条改动的 msgid 回落英文。重做工具：`.scratch-research/e7/po-lib.cjs` + `po-apply.cjs`（gitignore，仅本机）。

