# 房间（Rooms）功能设计 — v0.1 草案

> 位置：主页侧栏「好友」下面新增「房间」。UI 照抄好友页（`src/interface/Friends.tsx`）的骨架：Header + 左侧 NavigationRail + 右侧列表。
> 后端：按 ADR-001 v0.4 自编译深 fork，新增 crate `stoat/crates/services/rooms`，挂到 delta 的 `/rooms`。

---

## 1. 房间是什么

房间 = **一次异地组网**：一群人在同一个虚拟局域网里玩 LAN 联机游戏，附带成员状态、邀请、权限。

- 每个房间绑定一种**组网后端**（Provider）：**EasyTier** 或 **Headscale**（Tailscale 的自建控制端），实例管理员可以在配置里接任意自建节点
- 每个房间有一个**可见范围**：🌍 公开 / 🔒 仅邀请 / 🖥️ 仅某服务器（可细化到某频道）
- 真正"连进去"需要桌面客户端（跑 EasyTier / Tailscale）；网页端负责创建、邀请、看状态，点"加入组网"时唤起桌面端

---

## 2. 概念模型

| 实体 | 字段（核心） | 说明 |
|---|---|---|
| `Room` | id, name, description, game?, provider(`easytier\|headscale\|…`), scope, max_members, owner_id, status(`active\|closed`), network(加密: network_name / secret / subnet / provider_ref), created_at | 房间本体 |
| `Room.scope` | `{ type: "public" } \| { type: "invite" } \| { type: "server", server: id, channel?: id }` | 谁能加入 |
| `RoomMember` | room_id, user_id, role(`owner\|member`), state(`joined\|connecting\|online\|offline`), virtual_ip?, peer_info? (直连/中继、ping), joined_at, last_seen | 成员与组网状态 |
| `RoomInvite` | code, room_id, created_by, max_uses?, uses, expires_at? | 仅邀请模式的门票；公开/服务器房间也可用邀请链接当快捷入口 |
| Provider 配置 | `[rooms.providers.<name>]` type / endpoint / 凭据 / peers 列表 / 地区 | 在 `Revolt.toml`，管理员维护；创建房间时可选，默认第一个 |

### 可见范围 → 加入规则
- **public**：出现在「公开房间」列表，任何登录用户可加入（受 max_members 限制）
- **invite**：不列出；必须持有有效邀请码（未过期、未用完、未撤销）
- **server / channel**：必须是该服务器成员；若指定 channel，还要对该频道有 `ViewChannel` 权限（直接复用 `revolt_permissions` 计算）。房间可由服务器管理员在频道内发起，频道里出现一张房间卡片（Phase 3）

房主可以：改名字 / 范围 / 人数上限、踢人、重新生成网络密钥（所有人重连）、关闭房间。

---

## 3. 组网层抽象

> 详细设计已独立成文：[networking-design.md](networking-design.md)（Provider trait、EasyTier / Headscale 流程、桌面端 join 协议、Spike 清单）。下面是摘要。

```rust
// crates/services/rooms/src/provider/mod.rs
#[async_trait]
pub trait NetworkProvider: Send + Sync {
    async fn create(&self, room: &Room) -> Result<NetworkHandle>;
    async fn add_member(&self, net: &NetworkHandle, m: &RoomMember) -> Result<MemberCredentials>; // 给桌面端的入网参数
    async fn remove_member(&self, net: &NetworkHandle, m: &RoomMember) -> Result<()>;
    async fn rotate_secret(&self, net: &mut NetworkHandle) -> Result<()>;
    async fn delete(&self, net: NetworkHandle) -> Result<()>;
    async fn health(&self) -> Result<()>;
}
```

### EasyTier（首选，零控制面）
- 房间 = `network-name = e7-room-<id>` + 随机 `network-secret`；子网从池里分 `10.<a>.<b>.0/24`（避开 192.168/16 和常见 10.0.0/24），成员依次拿 .2 .3 …
- 入网参数（下发给桌面端）：`--network-name … --network-secret … --ipv4 10.a.b.n/24 --hostname <用户名> --peers udp://<节点>:11010,…`
- 自建 = 自己跑一个或多个公共 peer 节点（UDP 11010 + TCP 中继），写进 Provider 的 peers
- 不需要任何 API，最简单；缺点是中继节点带宽要自己扛

### Headscale（第二种，适合想用 Tailscale 客户端的人）
- 房间 = Headscale 用户 `room-<id>`；每个成员一张 preauth key（tag: `room-<id>`）；桌面端执行 `tailscale up --login-server <实例> --authkey <key>`
- 隔离靠 Headscale 的 policy：只允许同 tag 互访（`headscale policy set`，或 API `PUT /api/v1/policy`），房间关闭时删用户
- 自建 = 跑 Headscale（BSD-3）+ 可选 DERP 中继；用户本机要装 Tailscale 客户端（我们不能打包 tailscaled）
- IP 由 Headscale 分配（100.64.0.0/10），状态从 `headscale nodes list` 或客户端上报获取

### 桌面端怎么加入
1. 网页 / 桌面端点「加入组网」→ 深链 `e7://room/<id>/join`
2. 桌面端（fork for-desktop）：`GET /rooms/:id/members/@me/credentials` → 启动 sidecar（EasyTier 内嵌二进制；Headscale 则调系统 tailscale）
3. 连上后每 30 秒 `PUT /rooms/:id/members/@me` 上报 {state, virtual_ip, peers[直连/中继, ping]}；服务端 90 秒没心跳标 offline
4. 游戏退出 / 用户离开 → sidecar 停止 → state=joined

---

## 4. API 草案（挂在 delta：`/rooms`）

```
GET    /rooms                      我加入的房间（含 state）
GET    /rooms/public?game=&q=      公开房间列表（分页）
POST   /rooms                      创建 {name, description?, game?, provider?, scope, max_members}
GET    /rooms/:id                  详情（按 scope 校验可见性；非成员拿不到 network）
PATCH  /rooms/:id                  房主改设置
DELETE /rooms/:id                  关闭房间
PUT    /rooms/:id/members/@me      加入（校验 scope / 邀请码 ?code= / 满员）
DELETE /rooms/:id/members/@me      离开
DELETE /rooms/:id/members/:uid     房主踢人
GET    /rooms/:id/members/@me/credentials   仅成员：入网参数（桌面端用）
PUT    /rooms/:id/members/@me/heartbeat      桌面端上报状态
POST   /rooms/:id/invites          创建邀请 {max_uses?, expires_in?}
DELETE /rooms/:id/invites/:code    撤销
POST   /rooms/:id/rotate-secret    重生成密钥
```

## 5. 事件（走现有 RabbitMQ → bonfire）

在 `core/database/src/events/client.rs` 的 `EventV1` 增加变体，用 `publish_event` 发给房间成员（频道 = `room:<id>`，bonfire 侧需确认订阅模型；不行就退回按用户 `user:<id>` 扇出）：
`RoomCreate / RoomUpdate / RoomDelete / RoomMemberJoin / RoomMemberUpdate / RoomMemberLeave / RoomInviteCreate`。
客户端在 `src/lib/Client.ts` 事件表里补上同名事件，Rooms 页据实时刷新成员状态。

## 6. 数据模型（Mongo，与 Stoat 同库，索引 Room.id / RoomMember(room_id,user_id) 唯一）

与第 2 节字段一致；network 字段用 `revolt-files` 同款加密；RoomInvite.code 用 nanoid，不可枚举。

---

## 7. UI 设计（照抄好友页）

### 7.1 侧栏入口（`HomeSidebar.tsx`）
在 Friends 下面加一个 MenuButton：图标 `meeting_room`，文字「房间」，`href="/rooms"`，路径以 `/rooms` 开头时高亮；有入群/被邀请未处理时右上角角标。

### 7.2 房间页（`src/interface/Rooms.tsx`，路由 `/rooms/*`）

```
┌──┬──────────────────────┬──────────────────────────────────────────────────────────────┐
│🏠│ Conversations        │ 🏠 房间                                                       │
│S1│  ▸ Home               │ ┌────┬──────────────────────────────────────────────────────┐ │
│S2│  ▸ Friends            │ │ ＋ │ 我的房间 — 持续组网 (2)                   [加入组网]  │ │
│S3│  ▸ 房间 (选中)         │ │▦  │   🎮 帕鲁开黑      3/8 · EasyTier · 🔒 仅邀请  ● 在线  │ │
│  │  ▸ Saved Notes       │ │    │   🎮 红警怀旧局    2/6 · Headscale · 🌍 公开     ○ 等待  │ │
│  │ Direct Messages      │ │🌐 │ 公开房间                                               │ │
│  │  ...                 │ │    │   🎮 泰拉瑞亚 纯净生存  5/10 · EasyTier · 🌍 公开  [加入] │ │
│  │                      │ │    │   🎮 饥荒 联机版 大陆   1/6 · EasyTier · 🌍 公开  [加入] │ │
│  │                      │ │＋ │ 创建房间                                               │ │
│  │                      │ │    │   (点进去是创建表单，见 7.4)                             │ │
└──┴──────────────────────┴─┴────┴──────────────────────────────────────────────────────┴─┘
```

结构一对一映射 Friends.tsx：`Base` → `Header placement="primary"`（HeaderIcon `meeting_room` + 「房间」）→ `main` → `NavigationRail contained`（`page` signal）→ 右侧 `use:scrollable` 列表按 `page` `Switch`。

| NavigationRailItem | value | 内容 |
|---|---|---|
| 我的房间 | `mine` | `List` 分三段：进行中（我是成员且 active）/ 可加入（我被邀请但未加入）/ 已结束 |
| 公开房间 | `public` | 公开房间列表，每行尾部「加入」 |
| 创建房间 | `create` | 创建表单（替代好友页的「添加好友」弹窗，因为字段多） |

### 7.3 房间条目（`RoomEntry`，对应 Friends 的 `Entry`）
```
<ListItem>
  <Avatar slot="icon" shape="square" src={游戏图/首字母} overlay={组网状态点：在线绿 / 等待灰} />
  <OverflowingText>房间名</OverflowingText>            ← 主文本
  <secondary>3/8 · EasyTier · 🔒 仅邀请</secondary>     ← 副文本（人数 · 后端 · 范围）
  尾部：成员 → 「进入」；非成员 → 「加入」；房主多一个 ⋯ 菜单（设置 / 邀请 / 关闭）
</ListItem>
```
点击整行进入房间详情（7.5）；右键上下文菜单：复制邀请链接 / 离开 / 举报。

### 7.4 创建房间表单（`create` 页）
```
创建房间
  房间名        [ 帕鲁开黑                       ]
  游戏（可选）  [ 搜索/选择 · 帕鲁 / 泰拉 / 饥荒 / 自定义 ]
  描述          [ 一句话说明                     ]
  组网后端      ( ) EasyTier   ( ) Headscale     ← 只显示实例启用的；默认第一个；旁边 ⓘ "自建节点由管理员配置"
  人数上限      [ 8 ]
  谁可以加入    (●) 公开    ( ) 仅邀请    ( ) 仅某个服务器
                 └ 选服务器后出现：服务器 [▾]  频道（可选）[▾]
                                              [     创建房间     ]
```
提交 `POST /rooms` → 成功后跳到房间详情。

### 7.5 房间详情（`/rooms/:id`，替换右侧列表区域，侧栏不变）
```
← 返回房间        帕鲁开黑            🔒 仅邀请 · EasyTier · 3/8
                   一起挖矿，晚上 8 点开
  ┌ 成员 ───────────────────────────────────────────┐  ┌ 操作 ────────────────┐
  │ ● 星野   @hoshino   10.13.7.2    直连  28ms  房主 │  │ [ 加入组网 ]         │
  │ ● 老K    @laok      10.13.7.3    中继  90ms      │  │ [ 复制邀请链接 ]     │
  │ ○ Momo   @momo      —            未连接           │  │ 网页端提示：          │
  │ ＋ 邀请更多人                                    │  │ 组网需要桌面客户端 →  │
  └───────────────────────────────────────────────────┘  └──────────────────────┘
  房主可见：编辑设置 / 重生成密钥 / 踢人 / 关闭房间
```
- 「加入组网」：桌面端直接起 sidecar；网页端显示深链提示 `e7://room/<id>/join` + 下载按钮
- 成员行实时更新（事件 `RoomMemberUpdate`）：IP、直连/中继、ping、在线点
- 「仅服务器」房间：详情里显示来源服务器/频道，非成员点进去提示"需要加入 XX 服务器"

### 7.6 通知与入口
- 邀请：`/rooms/join/<code>` → 弹窗（像邀请加入服务器的 `invite` 弹窗）显示房间名 / 人数 / 范围 → 「加入」
- Phase 3：频道内房间卡片（系统消息 + 嵌入），按钮「加入房间」

---

## 8. 改动点清单（最小化对上游的触碰）

| 仓库 | 文件 | 改动 |
|---|---|---|
| stoat | `crates/services/rooms/`（新 crate） | 模型 / 权限 / Provider / 路由，**所有逻辑在这** |
| stoat | `crates/delta/Cargo.toml` + `routes/mod.rs` | 加依赖 + 一行挂载 `"/rooms" => revolt_rooms::routes()` |
| stoat | `crates/core/database/src/events/client.rs` | `EventV1` 增加 `Room*` 变体（纯追加） |
| stoat | `crates/core/config/Revolt.toml` + settings.rs | `[rooms]` 配置段（providers、子网池、默认值） |
| web | `src/index.tsx` | 路由 `/rooms/*`、`/rooms/join/:code` |
| web | `src/interface/navigation/channels/HomeSidebar.tsx` | 加「房间」MenuButton |
| web | `src/interface/Rooms.tsx` + `rooms/` 目录 | 页面 / 条目 / 创建表单 / 详情 |
| web | `src/lib/Client.ts` + `src/lib/classes/Room*.ts` | 事件与客户端类（照 `Server.ts` 的写法） |
| desktop | `src/native/` + preload | 深链 `e7://`、sidecar、心跳（Phase 2） |

---

## 9. 分阶段

| 阶段 | 内容 | 估时 |
|---|---|---|
| R1 | 数据模型 + CRUD + 三种范围 + 邀请 + 成员列表 + 事件 + 全部 UI（组网参数先用占位） | 1–2 周 |
| R2 | EasyTier Provider + 桌面端深链 / sidecar / 心跳；真实入网 | 1–2 周 |
| R3 | Headscale Provider + 频道房间卡片 + 通知 | 1–2 周 |

## 10. 管理入口

不做人面板。节点 / 房间 / 公告全部通过 **@systembot**（私信 only）的 slash command + 按钮管理，节点存 `rooms_providers` 集合、运行时热生效；详见 [interactions-design.md](interactions-design.md)。

## 11. 待拍板
1. 默认 Provider 是 EasyTier 还是 Headscale？两个都开还是先一个？
2. 公开房间要不要审核 / 举报下架？
3. 「仅服务器」是否还要支持"某身份组才可加入"？
4. 子网池：用 10.x.y.0/24 还是 172.16-31？
5. 房间是否绑定语音频道（复用 Stoat 语音）？建议 R3 再做。