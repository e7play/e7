# e7 · 游戏社区平台 — 项目规划（v0.4）

> **定位**：自研一套 Discord 式社区平台（服务器 / 频道 / 文字 / 语音 / 身份组），内置 **Mod 中心**（Thunderstore 兼容，r2modman 一键安装）与 **异地组网开黑房间**，Web + 桌面启动器两端。
>
> v0.2 变更：聊天平台从「集成 Discord」改为「自研」。原 v0.1 的 Discord Bot / OAuth 设计全部作废，改为自有账号体系与原生集成。
>
> v0.3 变更：实测 Stoat（原 Revolt）后新增路线 B「基于 Stoat 薄 fork + 旁路服务」，**推荐优先走 B**；路线 A 的设计保留作为兜底。
>
> v0.4 变更：路线 B 定为「**自编译深 fork**」—— Mod 中心与组网强依赖 Stoat，改为原生实现（新增 crate / 原生页面，不走 Bot / Webhook 旁路）；补充实测得到的自编译构建链。

---

## 0. 范围判断（先说实话）

Discord 的功能面非常大（文字、语音、视频、屏幕共享、线程、论坛、机器人平台、Nitro、动态、商城…）。小团队「复刻 Discord」失败的原因几乎都是范围失控。本规划的策略：

1. **只做日常用得到的 80%**：服务器 / 频道分类 / 文字 / 语音 / 身份组权限 / 表情反应 / 回复 / 附件 / 未读与提及 / 私信 / 邀请 / 基础管理。
2. **硬骨头用成熟组件**：语音 SFU → LiveKit（自托管）；全文搜索 → Meilisearch；图片处理 → sharp；文件 → S3；推送 → Web Push / 自有长连接。
3. **明确不做（至少一年内）**：Nitro/加速、贴纸、论坛/舞台频道、线程（Phase 4 再评估）、视频通话、开放机器人平台（Phase 4）、联邦互联、E2EE、原生移动端（先 PWA）。
4. **规模目标先定小**：首版按「峰值 1,000 在线、50 个语音频道、单服务器 5,000 成员」设计，架构上留扩展点，不过度设计。

---

## 1. 路线决策：自研 vs 基于 Stoat（原 Revolt）—— ADR-001 评估

> 2026-12-02 实测：克隆了 `stoatchat/stoatchat`、`stoatchat/for-web`、`stoatchat/self-hosted` 并阅读官方 FAQ（developers.stoat.chat/faq）。

### 1.1 Stoat 现状（事实）
- Revolt 于 2025 年改名 **Stoat**，团队在欧洲，GitHub 2.9k 关注；**非常活跃**：后端最后提交 2026-11-28（v0.16.x），前端 2026-11-30（v0.18.2），self-hosted 2026-11-22，月度发版。
- 仓库：
  - `stoatchat/stoatchat` — Rust 后端 monorepo（约 5.8 万行）：`delta`(REST API) / `bonfire`(WebSocket 事件) / `autumn`(文件) / `january`(代理与嵌入预览) / `gifbox` / `crond` / `pushd`(Web Push) / `voice-ingress`(语音 webhook)；core：database(MongoDB)、models、permissions、presence、ratelimits、parser。
  - `stoatchat/for-web` — 新前端 **Solid.js**（约 7.8 万行 TS/TSX，Panda CSS + mdui + Lingui + TanStack Query + LiveKit）。
  - `stoatchat/for-legacy-web` — 旧 React 前端 Revite（维护模式）。
  - `stoatchat/for-desktop` — Electron 桌面壳（electron-forge）。
  - `stoatchat/self-hosted` — Docker Compose 一键部署；另有 `javascript-client-sdk`。
- 运行栈：MongoDB 8、Valkey、RabbitMQ、MinIO、Caddy + 9 个官方镜像，最低 2 vCPU / 2 GB。
- 功能覆盖：服务器 / 频道分类 / 文字 / 语音(LiveKit) / 身份组与权限 / 自定义表情 / 嵌入 / 回复 / 反应 / 置顶 / 举报 / 审核日志 / 邀请 / 好友与私信 / MFA / 会话管理 / **Bots** / **Webhooks** / Discover / 消息搜索。缺：论坛频道、舞台、线程（部分）、消息按钮组件。
- 新前端未完成项（官方 feature matrix）：**语音 v2 / 屏幕共享 / 摄像头 🚧**、桌面通知 🚧、**Web Push ⛔**、服务器设置里的成员列表 🚧、语言切换 🚧；桌面端不默认支持自定义实例（需 fork 改地址）。
- 许可与品牌（官方 FAQ）：后端、前端均 **AGPL-3.0**。修改并上线 → **必须公开全部源码改动**并署名；**不得用 Stoat 品牌 / 品牌资产宣传你的实例**，不得让人误以为与官方有关；软件本身 "unbranded"。

### 1.2 对比

| 维度 | A. 从零自研 | B. 基于 Stoat（薄 fork + 旁路服务） |
|---|---|---|
| 到可用版 | 2 人 ≈ 5–6 个月 | 2 人 ≈ 3–4 个月（文字 2–3 周、桌面 4–6 周、Mod + 组网 6 周、语音看上游） |
| 文字 / 权限 / 管理 | 全部自己写 | 现成、经过多年验证 |
| 语音 | 自己接 LiveKit（6 周） | 上游已接 LiveKit，但**新客户端语音仍在开发中**（最大不确定项） |
| 与 Mod 中心 / 组网整合 | 原生 | 通过 **Bot + Webhook** 旁路；客户端加入口需改 Solid 代码 |
| 技术栈 | TS 全栈（自选） | **Rust + Solid.js + Mongo + RabbitMQ**，团队不会就是硬门槛 |
| 国内适配 | 自己做 | Web Push 新客户端未实现；hCaptcha 可配置关闭；其余同自研 |
| 许可 | 自有 | AGPL：所有改动开源、换品牌、署名 |
| 维护 | 自己背 | 跟上游 rebase；官方迭代快是双刃剑 |
| 运维 | PG + Redis + LiveKit | 14 个容器（Mongo / RabbitMQ / MinIO …） |

### 1.3 结论与决定（v0.4）：路线 B = 基于 Stoat **自编译（深 fork）**

决定：**不走薄 fork，自己编译 Stoat 全家桶**。理由：Mod 中心与异地组网强依赖 Stoat 的账号 / 服务器 / 频道 / 语音，自编译后可以直接链接 `revolt_database`、`revolt_models`、权限计算和 Session 中间件，在客户端里做原生页面和事件，不需要 Bot / Webhook 旁路，也没有第二套身份体系。

前提：
1. **接受 AGPL**：所有改动开源、换品牌、署名。
2. **语音可用性过 Spike**：用 for-web 实测语音频道（加入、mute、PTT、共享）。若新客户端语音不可用，备选：等上游 / 自己补 Solid 代码 / 文字先上。
3. **Rust 能力从「兜底」变成「必需」**：至少一人能读写 Rust（Rocket / axum、Mongo 驱动、tokio），一人能写 Solid.js。

**深 fork 原则**（把 rebase 成本压到最低）：
- **改动隔离**：新功能放在新增的 crate / 目录里，而不是在上游文件里插代码——后端新增 `crates/services/e7`（mods + rooms 两个模块，复用 workspace 的 `core/*`），前端新增 `src/interface/{mods,rooms}`；对上游文件的改动只限品牌、路由挂载、构建配置几处，用小 commit 维护以便 rebase。
- **数据**：新集合直接走 `revolt_database` 的 Mongo（与 Stoat 同库，索引 / 迁移工具复用），不再引入 Postgres；包文件存 MinIO 独立 bucket。
- **实时**：房间状态通过 `revolt_database::events` 发到 RabbitMQ → `bonfire` 自然扇出，客户端只需新增事件类型（`ROOM_*`），不另起 WebSocket。
- **上游同步**：`upstream` 远端 + 每月 rebase；rebase 前先跑我们自己的集成测试（Mod 上传→发布→r2modman 安装；建房→加入→语音→组网）。

前提 1 或 3 不满足 → 回到路线 A，后文第 4 节的设计仍然有效。

### 1.4 自编译构建链（2026-12 实测）

| 环节 | 做法 | 实测踩坑 |
|---|---|---|
| 后端 | **已实测通过**：Rust 1.92（必须，`rust-toolchain.toml` 钉死；宿主机 1.100 编不过它用的老 redis-rs fork），`cargo build --locked --release`，894 个 crate，`-j 5` + 关 LTO（`CARGO_PROFILE_RELEASE_LTO=false`）约 15 分钟、峰值约 4 GB 内存；产物是动态链接 Arch glibc 2.44 / OpenSSL 4 的二进制，用 `deploy/build-local-images.sh` 在 `archlinux:base` 上打成 `e7/*:local` 薄镜像（需 dav1d / openssl / lcms2 / brotli / zstd） | ① 沙箱里宿主机进程活不过单次命令，服务必须进容器；② `redis_kiss`（presence）自己读 `REDIS_URI`，镜像里已设 `redis://redis`；③ 9000 端口被占，MinIO 映射到 19000；④ CI 应改用上游多阶段 Dockerfile 在容器内编译（Debian 基础镜像，可复现），薄镜像只做本地开发 |
| 前端依赖 | Node 26 + pnpm 11（`packageManager` 锁死，低版本拒绝安装），`pnpm install --frozen-lockfile` | npm 缓存指向只读路径会 EROFS，用 `npm_config_cache` 指到工作区 |
| 前端子模块 | `solid-livekit-components` 必须先 `tsup` 构建，否则 vite 报 Failed to resolve entry | 品牌资源子模块在 `git.stoatinternal.com`（`update = none`）拿不到，**必须换成自有 `packages/client/assets`**，缺一张图构建就失败 |
| 代码生成 | `panda codegen`（prepare 自动跑）；`lingui compile --typescript` | 必须加 `--typescript`，默认 CJS 输出让 Rollup 报 "messages" is not exported；自带 `zh-Hans` / `zh-Hant` 翻译 |
| 构建 | `vite build` | Node 默认堆不够会 core dump，需 `NODE_OPTIONS=--max-old-space-size=6144`，约 30 秒 |
| 本地开发 | 基础设施（Mongo 8 / Valkey / RabbitMQ / MinIO / LiveKit）用 `self-hosted` 的 compose 起，`cargo run` 跑服务，`vite dev` 用 `VITE_HOST` / `VITE_API_URL` / `VITE_DEV_*` 指向本地 | 自定义 `codegen.plugin.ts` 会给 `use:scrollable` 等指令自动注入 import，源码里不要手写 |
| 本地联调 | Caddy 按 `{$HOSTNAME}` 分流 `/api` `/ws` `/autumn` `/january` `/livekit`；换端口要同步改 `Revolt.toml` 的 `[hosts]` 与 `stoat.json` | 注册会拦一次性邮箱域名（`example.com` 直接 401）；建频道用 legacy 类型 `"Text"`，响应字段 `_id`

---

## 2. 用户故事

**玩家**
1. 注册/登录 → 通过邀请链接进入「XX 游戏社区」服务器 → 看公告频道 → 点「Mod 中心」→ 一键用 r2modman 安装 → 进入「开黑」频道的房间 → 启动器自动组网 + 进入语音 → 启动游戏。
2. 在任意频道 @朋友 / 回复 / 发图 / 发表情反应；有人 @ 我时桌面托盘弹通知。
3. 私信朋友，或加入房间里的语音频道开黑。

**Mod 作者**：在 Mod 中心创建 package、上传版本 → 自动发布到 #mod-发布 频道（系统消息）→ 看下载量 / 评论。

**房主 / 管理员**：建服务器、配身份组与频道权限、发邀请、封禁/禁言、看审核日志；创建开黑房间 → 生成邀请卡片 → 成员一键加入。

---

## 3. 系统架构

```
                    ┌───────────────────────── 客户端 ─────────────────────────────┐
                    │ Web SPA (React)   Electron 启动器 = SPA + 托盘/通知 + 组网 + r2modman fork │
                    └──────────┬───────────────────────────────┬────────────────────┘
                               │ HTTPS (REST)                   │ WSS (Gateway)          WebRTC (UDP/TCP/TURN)
                      ┌────────▼─────────┐             ┌────────▼─────────┐          ┌──────────────┐
                      │  API 服务 (REST)   │             │  Gateway (WS)     │          │ 语音 SFU      │
                      │  users·guilds·    │             │  事件分发/在线/输入  │          │  LiveKit 自托管│
                      │  channels·messages│             │  心跳/断线恢复      │          │ (+内嵌 TURN)  │
                      │  files·rooms·mods │             └────────┬─────────┘          └──────▲───────┘
                      └───┬───────┬───────┘                    │ 订阅/发布                  │ 发 token
                          │       │                            │                          │
   ┌──────────┐   ┌───────▼─┐  ┌──▼──────────┐             ┌─────▼──────────┐     ┌─────────┴──────┐
   │ Postgres │   │  Redis   │  │ Meilisearch │◄────────────│  Worker        │     │  Voice 服务     │
   │ 元数据/消息│   │ 缓存/PubSub│ │ 全文索引     │    异步索引   │  推送/索引/图片  │     │ 发 LiveKit token│
   └──────────┘   │ 会话/在线  │  └────────────┘             │  通知/清理      │     └────────────────┘
                  └──────────┘                              └───────┬────────┘
                                                                    │
                      对象存储 S3/OSS ◄── 附件/头像/表情 ◄──────────────┘     组网公共节点 (EasyTier) ◄── 启动器 sidecar
```

| 服务 | 职责 | 扩展性 |
|---|---|---|
| API | 所有 REST：账号、服务器、频道、消息、文件、邀请、管理、Mod、房间 | 无状态，水平扩展 |
| Gateway | WebSocket 长连接，事件扇出，presence，typing，resume | 无状态（状态在 Redis），按连接数扩展 |
| Voice | LiveKit 自托管 + 我们的服务发 token / 同步语音状态 | LiveKit 可横向扩 |
| Worker | 队列消费：推送、搜索索引、图片处理、定时清理、统计 | BullMQ |
| 组网 | EasyTier 公共节点（国内） | 单节点起步 |
| Mod 中心 | Thunderstore 兼容 API（可作为 API 服务的一个模块） | — |

---

## 4. 聊天平台设计

### 4.1 领域模型
- **服务器 (Guild)**：一个社区。可绑定若干 **游戏 (Game)**（决定 Mod 中心范围、开黑房间可建的游戏）。
- **频道分类 (Category) → 频道 (Channel)**：类型 text / voice / announcement；DM 是无 guild 的特殊 channel（1:1 与群聊共用）。
- **身份组 (Role)**：名称、颜色、权限位、层级、是否可提及、是否单独显示；`@everyone` 为默认身份组；服务器 owner 拥有一切权限。
- **成员 (Member)**：服务器内的昵称、头像、身份组；**用户 (User)**：全局唯一账号。
- **消息 (Message)**：内容（Markdown 子集）、附件、嵌入、回复、反应、置顶；系统消息（入服、房间创建、Mod 发布）。
- **开黑房间 (Room)**：一等对象，绑定一个语音频道 + 一个虚拟网络 + 一款游戏；成员 = 加入房间的人。
- **Mod 包 (Package / Version)**：见第 5 节。

### 4.2 权限模型（照抄 Discord 的精髓）
- 权限位（int flags）：VIEW_CHANNEL, MANAGE_CHANNELS, MANAGE_GUILD, MANAGE_ROLES, MANAGE_WEBHOOKS, CREATE_INVITES, ADMINISTRATOR, SEND_MESSAGES, MANAGE_MESSAGES, EMBED_LINKS, ATTACH_FILES, READ_HISTORY, MENTION_EVERYONE, USE_EXTERNAL_EMOJI, CONNECT, SPEAK, MUTE_MEMBERS, DEAFEN_MEMBERS, MOVE_MEMBERS…
- 计算：base = `@everyone` ∪ 成员身份组 ∪ 频道覆写（allow/deny，按身份组层级叠加）→ owner 全通过 → ADMINISTRATOR 全通过。
- 慢速模式、NSFW 标记、频道级禁言（timeout）。
- 服务端所有 REST 与 WS 事件都按权限过滤（**尤其事件扇出**：没权限的频道不能收到消息事件）。

### 4.3 实时网关（Gateway）
传输：`wss://gw.<域名>/ws`，JSON 帧 `{op, d, t?, s?}`。

| op | 名称 | 方向 | 说明 |
|---|---|---|---|
| 10 | HELLO | S→C | heartbeat_interval |
| 2 | IDENTIFY | C→S | token, presence；返回 READY |
| 3 | PRESENCE_UPDATE | C→S | 在线 / 离开 / 勿扰 / 隐身 |
| 4 | VOICE_STATE_UPDATE | C→S | 加入 / 切换 / 离开语音频道 |
| 13 | SUBSCRIBE | C→S | （自定义）订阅成员列表范围 / 频道输入状态 |
| 1 | HEARTBEAT | C→S | 带最后收到的 seq |
| 11 | HEARTBEAT_ACK | S→C | |
| 0 | DISPATCH | S→C | t = 事件名, s = 序号 |
| 6 | RESUME | C→S | session_id + seq，重放缺失事件 |
| 7 | RECONNECT | S→C | 服务端要求重连 |
| 9 | INVALID_SESSION | S→C | 是否可 resume |

事件：READY / GUILD_CREATE·UPDATE·DELETE / GUILD_MEMBER_* / GUILD_ROLE_* / CHANNEL_* / MESSAGE_CREATE·UPDATE·DELETE / REACTION_* / TYPING_START / PRESENCE_UPDATE / VOICE_STATE_UPDATE / VOICE_SERVER_UPDATE / READ_STATE_UPDATE（自定义）/ ROOM_*（自定义）/ INVITE_*。

- ID：Snowflake（64 bit，时间有序），消息按 id 排序即可分页（before / after / around）。
- Resume：每个 session 最近 1,000 条事件 / 5 分钟存 Redis Stream；断线 ≤ 5 分钟可续。
- 扇出：API 发布到 Redis `chan:g:{guild}` / `chan:c:{channel}` / `chan:u:{user}`；Gateway 节点按本机连接的订阅表过滤后下发；**权限过滤在发布侧计算收件人集合**。
- Presence：Redis 记录在线用户与其 guild 列表；≤ 2,000 在线的服务器全量广播；更大走按需订阅。
- 限流：连接数 / 用户 5；消息 5 条 / 5 秒 / 频道；REST 返回 bucket 头。

### 4.4 消息、未读与通知
- 发送管线：REST 校验 → Snowflake → DB 写入 → 计算提及（@用户 / @身份组 / @everyone 按权限）→ 更新收件人 ReadState（mention_count）→ 发布 → 异步：搜索索引、推送。
- 未读模型：ReadState(user, channel, last_read_message_id, mention_count)；未读 = channel.last_message_id > last_read_id；服务器级 = 聚合。
- 通知策略：默认「仅提及」，可按服务器 / 频道覆盖（全部 / 提及 / 无），静音频道不推；客户端上报「当前焦点频道」，正在看就不推桌面通知。
- 推送渠道：**海外** Web Push（VAPID）；**国内** Web Push 依赖 FCM 不可达 → 桌面端靠常驻连接 + 托盘通知；iOS 主屏 PWA 推送可用（APNs）；Android 国产浏览器不支持 → Phase 4 原生 App 接厂商推送。
- 删除软删 + 审计；编辑保留 edited_at。

### 4.5 语音（LiveKit 自托管）
| Discord 概念 | 实现 |
|---|---|
| 加入语音频道 | POST /channels/:id/voice/join → Voice 服务签发 LiveKit token（room = `ch_<channelId>`，identity = userId）→ 返回 url + token + VOICE_SERVER_UPDATE |
| 麦克风 / 耳机 | 客户端开关轨道 / 取消订阅；状态广播 VOICE_STATE_UPDATE |
| 按键说话、VAD | LiveKit 客户端 SDK |
| 屏幕共享 / 视频 | LiveKit 原生；限 720p、每频道并发 2 路共享（成本） |
| CONNECT / SPEAK / 闭麦他人 / 移动 | 入会前校验权限；服务端用 server SDK 改参与者权限 / 静音 / 踢出 |
| 谁在语音里 | VOICE_STATE_UPDATE 广播；LiveKit webhook 校准掉线 |
| NAT 穿透 | 开启 LiveKit 内嵌 TURN（UDP/TCP 443），必要时补 coturn |
| 多区 | 国内单区起步（阿里云 / 腾讯云），海外用户 Phase 4 加区 |

带宽估算（按量）：Opus 约 48 kbps/路，SFU 出口 = 发流 × 订阅者；10 人语音 ≈ 90 路 ≈ 4.3 Mbps ≈ 1.9 GB/小时；720p 共享 ≈ 2.5 Mbps/订阅者，10 人观看 ≈ 11 GB/小时 → 共享限流；按量计费约 ¥0.8/GB → 10 人语音 1 小时 ≈ ¥1.5。

### 4.6 文件与媒体
- 上传：预签名 PUT → S3 / OSS（MVP 限 25 MB，附件类型白名单）→ CDN 下发。
- 处理：sharp 生成缩略图 / 头像多尺寸 / 表情压缩（Worker）。
- 链接预览：服务端抓取 oEmbed / OG（域名白名单、超时、缓存）。
- 安全：图片重编码去 EXIF、非图片附件 ClamAV 扫描（Phase 2）、哈希去重（Phase 2）。

### 4.7 搜索
Meilisearch：索引 messages（guild_id / channel_id / author_id 过滤），查询时按用户可见频道过滤；删除同步。Phase 2 上线，MVP 可先 Postgres 全文。

### 4.8 客户端
**Web SPA**（工作量大头之一）
- 技术：Vite + React + TypeScript + Tailwind + shadcn/ui + Zustand（Gateway 事件驱动的本地缓存）+ TanStack Query（REST）+ i18next + react-virtuoso（消息虚拟滚动）+ DOMPurify（XSS）+ LiveKit React。
- 页面：登录/注册、服务器列表、频道列表（分类折叠、未读点）、聊天区（未读线、回复、反应、置顶、慢速模式提示）、成员列表（按身份组、在线状态）、语音条（在谁、谁在说、加入/离开/共享）、私信、设置（账号 / 通知 / 外观 / 快捷键）、服务器设置（身份组、频道、邀请、禁言、审核日志、封禁）、Mod 中心、开黑房间。
- 状态原则：所有实时数据以 Gateway 事件为准覆盖本地缓存；REST 只做拉取与变更。

**Electron 启动器**
- 装同一份 SPA，preload 暴露：托盘与原生通知、自启、麦克风权限、深链 `e7://`、游戏进程检测、EasyTier sidecar、r2modman fork（独立窗口或合并）。
- 自动更新 electron-updater；代码签名必须做。
- 自定义协议 `app://` 托管前端，API 走 HTTPS，CSP 严格。

**移动端**：Phase 4（iOS PWA 推送可用；Android 国内需原生 + 厂商推送）。

### 4.9 账号与安全
- 邮箱 + 密码（Argon2id），邮箱验证，登录限流；访问令牌 15 分钟 + 刷新令牌轮换；TOTP 2FA（Phase 2）。
- OAuth（Phase 2）：GitHub / Google（海外）；国内先邮箱，手机号 + 短信（Phase 3，需实名）。
- 上传校验、XSS 清洗、CSRF、CORS 白名单、速率限制、审计日志、管理员二次验证。
- 数据：Postgres 静态加密 + 备份；日志按国内要求留存 ≥ 6 个月。

### 4.10 国内合规
ICP 备案 + 公安备案；聊天内容审核（敏感词 + 举报 + 人工处理）；账号实名（手机号）；「提供组网 / 语音服务」需法务评估；mod 版权下架流程。

---

## 5. Mod 中心（Thunderstore 兼容）

- 包格式：zip 根目录 `manifest.json`（name / versionNumber / websiteUrl / dependencies）、`icon.png` 256×256、`README.md`、可选 `CHANGELOG.md`；版本只增不改。
- 对接 r2modman 三条路径：① 首发游戏已在 Thunderstore → 直接用官方源 + 一键安装按钮，不用 fork；② fork r2modman 改 API 地址 / 游戏列表 / 品牌，注册自己的 scheme（`e7mod://`）避免和 `thunderstore://` 抢注册；③ 备选：自写轻量 BepInEx 管理器。
- 兼容接口：community index、package 列表、版本列表、下载、icon、readme；index 走 Redis + CDN。
- 发布即消息：发布事件 → 系统账号发到 `#mod-发布`（原生集成，不需要外部 Bot）。
- 安全：路径穿越 / 炸弹 / manifest 校验 / 默认禁 `.exe .dll` / ClamAV / 作者绑定账号。
- **原生实现（v0.4）**：`crates/services/e7` 的 mods 模块，复用 Stoat 的 Session 鉴权、Mongo 与 MinIO（独立 bucket）；前端页面写在 for-web 内，用现有 session 直接调我们的路由；发布 → 频道系统消息。

---

## 6. 异地组网与开黑房间

- 选型：**EasyTier**（首选，国产、国内节点好、P2P + 中继）；备选 ZeroTier 自建 controller；Tailscale / Headscale / Netbird 为 L3 无广播，不适合 LAN 发现类游戏；商业产品无 API 不可集成。
- 房间 = 语音频道 + 虚拟网络 + 游戏：创建 → `network-name = e7-room-<id>`、随机 secret、子网 `10.<a>.<b>.0/24`（避开 192.168/16、10.0.0/24）→ 成员加入分配固定虚拟 IP → 启动器拉配置启动
  `easytier-core --network-name … --network-secret … --peers udp://cn.<域名>:11010 --ipv4 10.a.b.n/24 --hostname <用户名>`
- 状态：启动器通过 Gateway 心跳上报（peer / ping / 直连或中继）→ 房间卡片实时显示；全员离线 30 分钟自动回收。
- 一键流程：房间卡片「加入」→ 深链 `e7://room/<id>/join` → 启动器 组网 → 进语音 → 检测游戏 → 启动。
- 兜底：打洞失败走中继（限人数、同地区优先、UI 标明）。
- Spike 必验：LAN 广播（UDP）是否可用；虚拟 IP 自动分配；Windows 虚拟网卡需管理员与杀软误报；中继延迟。
- **原生实现（v0.4）**：rooms 模块把 Room 绑定到语音频道（一对一），加入即校验 CONNECT 权限并走 Stoat 自己的语音流程拿 LiveKit token；组网配置经我们的路由下发；成员状态通过 `revolt_database::events` 发布，bonfire 扇出 `ROOM_*` 事件，客户端原生渲染房间卡片。

---

## 7. 数据模型（核心）
- User / Identity / Session / ReadState / NotificationSetting / Relationship(Phase 4)
- Guild / GuildGame / Channel / ChannelOverwrite / Role / Member / MemberRole / Invite / Ban / Emoji / AuditLog
- Message / Attachment / Reaction / Thread(Phase 4) / Pin
- VoiceState(Redis) / Presence(Redis) / Typing(Redis)
- Room / RoomMember（含 network_name、secret 加密、subnet、virtual_ip、state）
- Game(id, slug, title, thunderstore_community, lan_support, exe_paths)
- Package / PackageVersion / DownloadStat
- Application / Webhook / SlashCommand（Phase 4）

## 8. 接口草案（节选）
```
POST /auth/register|login|refresh|logout
GET  /users/@me              PUT /users/@me
GET  /guilds                 POST /guilds              GET /guilds/:id
GET  /guilds/:id/channels    POST /guilds/:id/channels  PATCH|DELETE /channels/:id
GET  /guilds/:id/members     PUT|DELETE /guilds/:id/members/:uid/roles/:rid
GET  /guilds/:id/audit-log
GET  /channels/:id/messages?before=&limit=50    POST /channels/:id/messages
PATCH|DELETE /messages/:id    PUT|DELETE /messages/:id/reactions/:emoji
POST /channels/:id/typing     POST /channels/:id/pins/:mid
POST /channels/:id/invites    GET /invites/:code    POST /invites/:code
POST /channels/:id/voice/join   POST /channels/:id/voice/leave
POST /uploads/presign         GET /files/:key (CDN)
POST /rooms    POST /rooms/:id/join    GET /rooms/:id/state
GET  /mods?game=    POST /mods/:ns/:name/versions    GET /thunderstore/c/community/{c}/index/
```

## 9. 技术选型
| 层 | 推荐 | 备选 |
|---|---|---|
| 语言 | TypeScript 全栈（API / Gateway / Worker / Web / Electron 同语言） | Go（Gateway 连接密度更高）、Elixir/Phoenix（实时模型天然契合，团队稀缺） |
| API | Fastify（轻、快）或 NestJS | — |
| Gateway | ws / uWebSockets.js + Redis Pub/Sub + Streams | — |
| ORM | Drizzle | Prisma |
| DB | PostgreSQL 16（messages 量大后按 guild 哈希分区） | — |
| 缓存 / 队列 | Redis + BullMQ | NATS JetStream（事件总线升级时） |
| 搜索 | Meilisearch | Typesense |
| 语音 | LiveKit 自托管（Apache-2.0） | mediasoup |
| 文件 | S3 兼容（MinIO → OSS / COS / R2）+ CDN | — |
| 推送 | Web Push（海外）+ 自有长连接（国内） | 厂商推送（移动端） |
| Web | Vite + React + Tailwind + shadcn + Zustand + TanStack Query | — |
| 桌面 | Electron（与 r2modman 同栈） | Tauri |
| 组网 | EasyTier | ZeroTier |
| 部署 | Docker Compose 单机 → 云主机分服务 | K8s（不急） |
| CI / 观测 | GitHub Actions；Sentry + Uptime Kuma + Grafana | — |

## 10. 里程碑（按 2 人全职估算；1 人请翻倍）

### Phase 0 · Spike + ADR（2 周）
- 跑一遍 Revolt，写 ADR-001（自研 vs Fork）
- Gateway 原型：单节点 10k 连接扇出压测；Snowflake + 消息分页
- LiveKit 国内弱网打通（TURN）；Electron 壳 + 深链 + 托盘
- EasyTier 房间模型 + LAN 广播验证

### Phase 1 · 文字聊天 MVP（8 周）
- 账号（邮箱）、服务器 / 频道 / 分类 / 身份组 / 权限 / 邀请
- 消息 CRUD、附件、反应、回复、置顶、慢速模式、未读 / 提及
- Gateway：READY / 事件 / resume / presence / typing
- 管理基础：踢人 / 封禁 / 禁言 / 审核日志
- Web 客户端核心体验；系统消息

### Phase 2 · 语音 + 桌面端（6 周）
- LiveKit 语音频道、mute / deafen / PTT、720p 共享限流
- 自定义表情（静态）、链接预览、Meilisearch 搜索
- Electron 启动器：托盘通知、自启、自动更新、深链、国内通知策略
- 2FA、ClamAV、附件去重

### Phase 3 · Mod 中心 + 开黑房间（6 周）
- Thunderstore 兼容 API + 上传 / 审核 + r2modman fork（如需）
- Room 对象、房间卡片、启动器组网 + 游戏启动 + 状态心跳
- Mod 发布 → 频道系统消息；一键开服（MC / 泰拉）留 V2

### Phase 4 · 完善（持续）
线程、论坛频道、群聊 DM、好友、机器人 / Slash 命令 / Webhook、Automod、原生移动端、多区语音、视频通话

### 路线 B：基于 Stoat 自编译的里程碑（推荐）
| 阶段 | 时长 | 产出 |
|---|---|---|
| B0 Spike | 2 周 | ✅ 从源码编译全部服务并跑通（2026-12-04：Rust 1.92 编译 15 分钟，8 服务 + 前端 + 基础设施全部本地跑通，注册 / 发消息 / 传文件 / WebSocket 验证通过）；⏳ 语音 / 通知 / 中文实测；⏳ ADR-001 定稿 |
| B1 文字上线 | 2–3 周 | 品牌、中文补全、注册策略、国内服务器与备案、备份；CI 产出我们自己的镜像 |
| B2 Mod 中心（原生） | 4 周 | `crates/services/e7` mods 模块：Thunderstore 兼容 API、上传 / 审核、MinIO 存储；for-web 新增 Mod 中心页面；发布 → 频道系统消息 |
| B3 开黑房间（原生） | 4 周 | rooms 模块：Room ↔ 语音频道、EasyTier 配置下发、心跳事件经 bonfire 扇出；for-web 房间卡片 / 页面 |
| B4 桌面启动器 | 4–6 周 | fork for-desktop：指向实例、深链 `e7://`、托盘通知、EasyTier sidecar、游戏检测、r2modman fork |
| B5 跟随上游 | 持续 | 每月 rebase；上游语音 / Web Push 补齐后直接受益 |

**路线 B 到可用版 ≈ 4–5 个月（2 人；Rust 不熟则再加 1–2 个月学习曲线）**。

**可用版（Phase 1–3）≈ 22 周 ≈ 5–6 个月（2 人）。** 若接受 Fork Revolt，Phase 1 可压到 4–6 周。

## 11. 风险与合规
| 风险 | 说明 | 对策 |
|---|---|---|
| 范围失控 | 「顺便把线程 / 论坛也做了」 | MVP 清单冻结；新功能进 Phase 4 看板 |
| 实时层复杂度 | 事件扇出 / resume / presence 边界多 | 先单节点，Redis 中心化，压测驱动 |
| 国内推送不可达 | FCM 被墙 | 桌面常驻 + 托盘；移动端走厂商推送 |
| 语音成本与质量 | 带宽按量、NAT 严格 | TURN、共享限流、单区起步、监控 |
| 虚拟网卡 / 杀软 | 需管理员、误报 | 代码签名、安装器、白名单指引 |
| 内容合规 | 国内聊天需审核、实名、日志留存 | 敏感词 + 举报 + 法务评估 |
| 恶意 mod | 木马 | 禁可执行、扫描、审核 |
| 单点维护 | 一人项目烂尾 | 模块化、自动化部署、先小规模 |

## 12. 仓库结构
```
e7/                          组织名；下面 4 个仓库各自 fork 自 stoatchat/*
├─ stoat/                    fork stoatchat/stoatchat（Rust 后端）
│  ├─ crates/…               上游代码，尽量不动
│  └─ crates/services/e7/    ★ 我们的新服务：mods + rooms（链接 core/*）
├─ web/                      fork stoatchat/for-web（Solid.js 客户端）
│  ├─ packages/client/assets/                      ★ 替换为自有品牌资源
│  └─ packages/client/src/interface/{mods,rooms}/  ★ 我们的新页面
├─ desktop/                  fork stoatchat/for-desktop（Electron 壳）
│  └─ src/e7/                ★ EasyTier sidecar、游戏检测、r2modman fork 集成
├─ deploy/                   fork stoatchat/self-hosted（compose / Caddy / 配置模板，镜像指向我们的）
└─ docs/                     PLAN.md、ADR、API、网关协议
```

## 13. 待拍板
1. 是否接受 AGPL（所有改动开源、换品牌、署名）—— 路线 B 的硬前提
2. **谁来写 Rust** —— 自编译后是必需项，不是兜底；没人就得先招 / 先学
3. 自编译 CI 跑在哪：GitHub Actions（国内网络拉 Rust crates / 镜像慢）还是自建 runner
4. 用户群：国内 / 海外 / 两者（推送、语音区、备案、登录方式）
5. 规模预期：峰值在线、语音并发、同时房间数
6. 团队人数
7. 首发游戏（决定 Mod 中心与 LAN 需求）
8. 移动端优先级
9. 是否需要开放机器人平台（Phase 4，但影响账号 / 权限模型，早定）