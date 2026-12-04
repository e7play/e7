# 交互框架 + @systembot 设计 — v0.1 草案

> 决定：不做管理员面板。平台管理只通过 **@systembot**（私信 only，不进服务器不进频道），并给它配一套 **slash command + 按钮** 的交互框架（Stoat 目前没有，这是平台级新能力）。

---

## 1. 现状（源码核对）

- 消息上的 `interactions` 字段只管"允许哪些表情反应"，和命令交互无关 → 新概念用 `components` / `interactions` 端点区分
- Bot 模型已有 `interactions_url`（老的 HTTP 回调字段），第三方 bot 将来可以复用
- 没有系统用户；`insert_bot` 公开，启动时可以幂等创建 systembot
- 加好友路由**明确拒绝 bot**：`add_friend.rs:22`、`send_friend_request.rs:23`、`remove_friend.rs:21` 都 `return Err(IsBot)` → 对 System 用户要放行
- 客户端 composer 在 `components/app/interface/channels/text/Composition*.tsx`，目前没有 `/` 补全

---

## 2. 概念模型（照 Discord 精简）

| 概念 | 字段 | 说明 |
|---|---|---|
| Application | = 现有 `Bot` | 不新建实体，复用 bot 账号 |
| `ApplicationCommand` | id, bot_id, name, description, options[], default_permission, contexts | options: string / int / bool / user / channel / role / subcommand / choices；autocomplete 字段预留 |
| `Interaction`（请求） | type: 2 命令 / 3 组件, data{ id, name, options } 或 { custom_id, component_type }, channel_id, message_id?, user_id | 客户端 `POST /channels/:id/interactions` |
| `InteractionResponse` | type: 4 发消息 / 7 编辑消息 / 5 延后, message? | **同步返回**；服务端把响应落地成普通消息的创建/编辑 |
| `Message.components` | `Component[][]`：行 → {type:2 button, custom_id, label, style(primary / secondary / danger), emoji?, disabled?}；{type:3 select, …} 留到 IF3 | 随消息一起存储、下发、编辑 |

关键取舍：**客户端永远只处理"普通消息的创建/编辑"**。交互响应在服务端变成 `insert_message` / `edit_message`，再走现成的 `MessageCreate` / `MessageUpdate` 事件，bonfire 不用改，客户端状态机也不用加新事件。

---

## 3. @systembot

- **幂等创建**：服务启动时确保存在 `User{ flags: Bot + System, username: "systembot", display_name: "e7 管家" }` + `Bot{ token: 随机, owner: 系统 }`；ID 固定（用固定 ULID 方便前端识别）
- **私信 only**：`System` 用户不能被邀请进服务器 / 群组（server join、group add 路由拒绝）
- **不加置顶，走正常好友关系**：管理员在「好友 → 添加好友」里搜 `systembot`，**自动秒同意**（服务端直接写成双向 Friend，不经过 pending）；之后它就出现在好友列表和会话列表里，点开即私信
- 需要放行三处路由：add_friend / send_friend_request / remove_friend 对 System 用户跳过 IsBot 拒绝；add_friend & send_friend_request 命中 System 时直接互加。block_user 继续拒绝（不能屏蔽官方账号）
- 身份标识：bot 自带「BOT」标签，再加一个 System 徽章（复用现有 badges 机制），资料页简介写「e7 官方管理助手」
- 第一次成为好友时发一条欢迎消息（按钮：「查看命令」「节点状态」）
- **命令权限**：
  - public：`/help` `/room public-list` `/node status`（任何登录用户）
  - admin：`/node add / remove / test / list` `/room list / close` `/announce` `/admin add / remove`
  - admin 判定：集合 `instance_admins`（第一版由 Revolt.toml 的 `[rooms.admins]` 引导写入）；非 admin 输入 admin 命令 → 私信回复"无权限"，客户端补全列表里也不显示
- **审计**：每次 admin 操作写 `audit_log`（复用服务器审计日志结构，`server_id = null` 表示平台级）

---

## 3.1 防冒充：保留名规则

现状：用户名只做正则校验（`^(\p{L}|[\d_.-])+# 交互框架 + @systembot 设计 — v0.1 草案

> 决定：不做管理员面板。平台管理只通过 **@systembot**（私信 only，不进服务器不进频道），并给它配一套 **slash command + 按钮** 的交互框架（Stoat 目前没有，这是平台级新能力）。

---

## 1. 现状（源码核对）

- 消息上的 `interactions` 字段只管"允许哪些表情反应"，和命令交互无关 → 新概念用 `components` / `interactions` 端点区分
- Bot 模型已有 `interactions_url`（老的 HTTP 回调字段），第三方 bot 将来可以复用
- 没有系统用户；`insert_bot` 公开，启动时可以幂等创建 systembot
- 加好友路由**明确拒绝 bot**：`add_friend.rs:22`、`send_friend_request.rs:23`、`remove_friend.rs:21` 都 `return Err(IsBot)` → 对 System 用户要放行
- 客户端 composer 在 `components/app/interface/channels/text/Composition*.tsx`，目前没有 `/` 补全

---

## 2. 概念模型（照 Discord 精简）

| 概念 | 字段 | 说明 |
|---|---|---|
| Application | = 现有 `Bot` | 不新建实体，复用 bot 账号 |
| `ApplicationCommand` | id, bot_id, name, description, options[], default_permission, contexts | options: string / int / bool / user / channel / role / subcommand / choices；autocomplete 字段预留 |
| `Interaction`（请求） | type: 2 命令 / 3 组件, data{ id, name, options } 或 { custom_id, component_type }, channel_id, message_id?, user_id | 客户端 `POST /channels/:id/interactions` |
| `InteractionResponse` | type: 4 发消息 / 7 编辑消息 / 5 延后, message? | **同步返回**；服务端把响应落地成普通消息的创建/编辑 |
| `Message.components` | `Component[][]`：行 → {type:2 button, custom_id, label, style(primary / secondary / danger), emoji?, disabled?}；{type:3 select, …} 留到 IF3 | 随消息一起存储、下发、编辑 |

关键取舍：**客户端永远只处理"普通消息的创建/编辑"**。交互响应在服务端变成 `insert_message` / `edit_message`，再走现成的 `MessageCreate` / `MessageUpdate` 事件，bonfire 不用改，客户端状态机也不用加新事件。

---

## 3. @systembot

- **幂等创建**：服务启动时确保存在 `User{ flags: Bot + System, username: "systembot", display_name: "e7 管家" }` + `Bot{ token: 随机, owner: 系统 }`；ID 固定（用固定 ULID 方便前端识别）
- **私信 only**：`System` 用户不能被邀请进服务器 / 群组（server join、group add 路由拒绝）
- **不加置顶，走正常好友关系**：管理员在「好友 → 添加好友」里搜 `systembot`，**自动秒同意**（服务端直接写成双向 Friend，不经过 pending）；之后它就出现在好友列表和会话列表里，点开即私信
- 需要放行三处路由：add_friend / send_friend_request / remove_friend 对 System 用户跳过 IsBot 拒绝；add_friend & send_friend_request 命中 System 时直接互加。block_user 继续拒绝（不能屏蔽官方账号）
- 身份标识：bot 自带「BOT」标签，再加一个 System 徽章（复用现有 badges 机制），资料页简介写「e7 官方管理助手」
- 第一次成为好友时发一条欢迎消息（按钮：「查看命令」「节点状态」）
- **命令权限**：
  - public：`/help` `/room public-list` `/node status`（任何登录用户）
  - admin：`/node add / remove / test / list` `/room list / close` `/announce` `/admin add / remove`
  - admin 判定：集合 `instance_admins`（第一版由 Revolt.toml 的 `[rooms.admins]` 引导写入）；非 admin 输入 admin 命令 → 私信回复"无权限"，客户端补全列表里也不显示
- **审计**：每次 admin 操作写 `audit_log`（复用服务器审计日志结构，`server_id = null` 表示平台级）

，2–32 字符）+ 唯一性，**没有任何保留名单**；设置里的「Bots」页任何人都能建 bot，bot 的用户名就是创建时填的名字（`bots/create.rs:25 → Bot::create(db, info.name, …)`）。

规则（统一函数 `revolt_e7::is_reserved_name`，放在我们的 crate 里）：
- **规范化**：转小写，去掉 `_ . -` 和空格，再比对
- **子串禁用**：`system`、`admin`、`administrator`、`官方`、`e7管家`
- **精确禁用**：`e7`、`root`、`help`、`mod`、`moderator`、`support`、`staff`
- 默认表写在代码里，可用环境变量 `E7_RESERVED_NAMES_SUBSTRING / E7_RESERVED_NAMES_EXACT` 覆盖（逗号分隔），以后需要再进 Revolt.toml
- **System 账号豁免**（它们是服务内部创建的，不经过任何路由）

落地点（每处 1 行调用）：

| 位置 | 字段 | 现状 |
|---|---|---|
| `routes/onboard/complete.rs` | 用户首次用户名 | 只有正则 |
| `routes/users/change_username.rs` | 改用户名 | 只有正则 |
| `routes/bots/create.rs` | bot 名 = bot 用户名 | 只有正则 |
| `routes/bots/edit.rs` | 改 bot 名 | — |
| `routes/users/edit_user.rs` | display_name（可选，建议做） | — |

命中返回新错误 `ReservedUsername`（在 `core/result` 里追加一个变体，前端按现有错误弹窗展示）。

第二道防线：真正的 systembot 带 **System 徽章**（`UserBadges` 新加一位，只有数据库能写，用户/bot 创建者拿不到）+ 「BOT」标签，名字再像也伪造不了徽章。

---

## 4. 时序

```
用户在 DM 输入 "/"
  └─ 客户端 GET /bots/@systembot/commands（按当前用户权限过滤）
       └─ 弹出补全列表 → Tab 选项 → 回车
           └─ POST /channels/<dm>/interactions {type:2, data:{id, name, options}}
                └─ delta: 校验能在该频道发消息 → 找 bot → 调 handler
                     ├─ systembot：进程内直接调用（无网络）
                     └─ 第三方 bot：POST interactions_url（超时 3s → 返回 type 5 延后）
                          └─ 返回 {type:4, message{content, components}}
                               └─ delta insert_message(作者=bot) → MessageCreate 事件 → 客户端照常渲染

用户点消息上的按钮
  └─ POST /channels/<dm>/interactions {type:3, data:{custom_id, component_type}, message_id}
       └─ 校验：是该 DM 参与者 / 对该频道可见（可选 allowed_users）
            └─ handler 返回 {type:7, message{…}} → delta edit_message → MessageUpdate 事件
```

---

## 5. UI

### 5.1 加好友
```
好友 → 添加好友 → 输入 systembot → 「发送申请」→ 立即显示为已好友

Conversations                    好友 · 全部
  👤 alice                        🤖 e7 管家  [BOT] [官方]   ← 和普通好友一样
  🤖 e7 管家            (2)
```
不做置顶、不做特殊入口；它就是一个会自动同意的官方好友。

### 5.2 composer 的 slash 补全
```
┌───────────────────────────────────────────────┐
│ /node                                         │
│ ┌───────────────────────────────────────────┐ │
│ │ /node       管理 / 查看组网节点（管理员）      │ │
│ │ /node add   添加节点：类型 地址 --name --region│ │
│ │ /node test  测试某个节点的连通性              │ │
│ └───────────────────────────────────────────┘ │
│ 参数提示： <type: easytier 或 headscale> <endpoint> [name] [region] │
└───────────────────────────────────────────────┘
```
- 只显示"这个对话里能用的命令"：DM 里 = 对方 bot 的命令；频道里 = 该服务器内 bot 的命令（IF3 才开放第三方）
- 选中后 composer 变成结构化参数输入（当前参数高亮、类型/可选提示），不再是纯文本解析

### 5.3 按钮渲染
```
🤖 e7 管家
   节点列表（3）
   • 华南-1  easytier  udp://cn1.example:11010   ✅ 28ms
   • 华东-1  easytier  udp://cn2.example:11010   ✅ 41ms
   • 华北-1  headscale https://hs.example        ❌ 超时
   [ 测试全部连接 ]  [ 添加节点 ]  [ 刷新 ]
```
- 一行 ≤5 个按钮、≤4 行；点击后按钮进入 loading 直到响应；响应到达 = 消息被编辑（按钮区域随之更新）
- danger 样式用于"关闭房间 / 删除节点"这类不可逆操作，二次确认用**再发一条带按钮的消息**而不是弹窗

---

## 6. 改动点

| 仓库 | 位置 | 改动 |
|---|---|---|
| stoat | `crates/services/interactions/`（新） | 命令注册表、选项解析、分发、响应落地；`InteractionHandler` trait（进程内 / HTTP 回调两种实现） |
| stoat | `crates/services/systembot/`（新） | systembot 创建/置顶 + 全部命令实现（help / node / room / announce / admin），节点数据存 `rooms_providers` 集合 |
| stoat | `core/models` messages.rs | `Message.components`（纯追加，serde default） |
| stoat | `core/database` | `application_commands` / `instance_admins` / `rooms_providers` 集合；`UserFlags::System` |
| stoat | delta `routes/users/{add_friend,send_friend_request,remove_friend}.rs` | 对 System 用户放行并自动互加好友（各改 2–3 行） |
| stoat | delta onboard/complete、users/change_username、users/edit_user、bots/create、bots/edit | 调用保留名检查（各 1 行） |
| stoat | `core/result` + `core/models/v0/users.rs` | 追加 `ReservedUsername` 错误、`UserBadges::System` 徽章位（纯追加） |
| stoat | delta | `POST /channels/:id/interactions`、`GET /bots/:id/commands`、`PUT /bots/:id/commands`；server/group 加入路由拒绝 System 用户 |
| stoat | delta `routes/mod.rs` + Cargo.toml | 挂载（一行） |
| web | `components/app/.../Composition*.tsx` | `/` 补全 + 参数输入模式 |
| web | `components/app/.../Message.tsx` | 渲染 `components`，点击 → POST interaction，loading 态 |
| web | `src/lib/classes/Message.ts` + `Client.ts` | `components` 字段；`channel.triggerInteraction()` |
| web | 用户资料 / 添加好友弹窗 | 对 System 用户显示「官方」徽章、允许发送申请（现有 UI 对 bot 可能隐藏了加好友按钮，放行即可） |

---

## 7. 分阶段

实现位置：后端全部在 `stoat/crates/services/e7`（一个 crate，模块：commands / routes / systembot / reserved），上游只动了挂载、好友路由放行、保留名检查、徽章位和错误变体；管理员名单目前读环境变量 `E7_ADMINS`（逗号分隔 user id），加到 api 容器的 environment 即可。

| 阶段 | 内容 | 估时 |
|---|---|---|
| IF1 ✅ 2026-12-04 | 框架最小集：命令注册 + `/` 补全（点击插入，方向键导航留到 IF2）+ `POST /interactions` + 文本回复；systembot 启动时创建、加好友自动同意 + 欢迎消息；`/help` `/node status`；保留名规则；端到端冒烟全过 | 实际 1 天 |
| IF2 | 按钮：components 渲染 + 点击 + 编辑消息；`/node add` 向导；admin 权限 + 审计 | 1 周 |
| IF3 | select 组件；第三方 bot：`PUT /bots/:id/commands` + interactions_url 回调 + 延后响应编辑 | 2 周 |

房间功能（rooms-design.md）的 `/node` `/room` 管理命令全部跑在这套框架上；两者共用 `rooms_providers`。

## 8. 待拍板
已定：命令**只认 `/`**（不兼容 `!`）；systembot **不置顶**，管理员自己加好友（自动同意）。

待定：
1. 第三方 bot 开放时间：IF3 立刻做，还是先只给 systembot？
2. 按钮点击权限：DM 默认双方可点；频道里默认"能看频道即可点"，要不要支持 `allowed_users`？