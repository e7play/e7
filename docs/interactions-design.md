# 交互框架 + @systembot 设计 — v0.1 草案

> 决定：不做管理员面板。平台管理只通过 **@systembot**（私信 only，不进服务器不进频道），并给它配一套 **slash command + 按钮** 的交互框架（Stoat 目前没有，这是平台级新能力）。

---

## 1. 现状（源码核对）

- 消息上的 `interactions` 字段只管"允许哪些表情反应"，和命令交互无关 → 新概念用 `components` / `interactions` 端点区分
- Bot 模型已有 `interactions_url`（老的 HTTP 回调字段），第三方 bot 将来可以复用
- 没有系统用户；`insert_bot` 公开，启动时可以幂等创建 systembot
- 和 Bot 开私信：数据库层没有禁止，路由层待实测确认；客户端层面需要放行"给 bot 发消息"的入口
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
- **私信 only**：`System` 用户不能被邀请进服务器 / 群组（server join、group add 路由拒绝），不能被关注
- **客户端置顶**：DM 列表顶部固定一条「e7 管家」（图标 `smart_toy` + 「官方」徽章 + 未读角标）；点击 = `create_direct_message`；首次打开 systembot 发欢迎卡片（按钮：「查看命令」「节点状态」）
- **命令权限**：
  - public：`/help` `/room public-list` `/node status`（任何登录用户）
  - admin：`/node add / remove / test / list` `/room list / close` `/announce` `/admin add / remove`
  - admin 判定：集合 `instance_admins`（第一版由 Revolt.toml 的 `[rooms.admins]` 引导写入）；非 admin 输入 admin 命令 → 私信回复"无权限"，客户端补全列表里也不显示
- **审计**：每次 admin 操作写 `audit_log`（复用服务器审计日志结构，`server_id = null` 表示平台级）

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

### 5.1 DM 置顶
```
Conversations
 ┌──────────────────────────────┐
 │ 🤖 e7 管家           官方  (2) │ ← 固定第一项
 └──────────────────────────────┘
 Direct Messages
   👤 alice
   ...
```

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
| stoat | delta | `POST /channels/:id/interactions`、`GET /bots/:id/commands`、`PUT /bots/:id/commands`；server/group 加入路由拒绝 System 用户 |
| stoat | delta `routes/mod.rs` + Cargo.toml | 挂载（一行） |
| web | `components/app/.../Composition*.tsx` | `/` 补全 + 参数输入模式 |
| web | `components/app/.../Message.tsx` | 渲染 `components`，点击 → POST interaction，loading 态 |
| web | `src/lib/classes/Message.ts` + `Client.ts` | `components` 字段；`channel.triggerInteraction()` |
| web | `HomeSidebar.tsx` | 置顶 systembot，放行"给 bot 发消息" |

---

## 7. 分阶段

| 阶段 | 内容 | 估时 |
|---|---|---|
| IF1 | 框架最小集：命令注册 + `/` 补全 + `POST /interactions` + 文本回复；systembot 创建/置顶；`/help` `/node status` | 1–2 周 |
| IF2 | 按钮：components 渲染 + 点击 + 编辑消息；`/node add` 向导；admin 权限 + 审计 | 1 周 |
| IF3 | select 组件；第三方 bot：`PUT /bots/:id/commands` + interactions_url 回调 + 延后响应编辑 | 2 周 |

房间功能（rooms-design.md）的 `/node` `/room` 管理命令全部跑在这套框架上；两者共用 `rooms_providers`。

## 8. 待拍板
1. 命令只认 `/`，还是同时兼容 `!`？
2. systembot 的显示名：「e7 管家」还是别的？
3. 第三方 bot 开放时间：IF3 立刻做，还是先只给 systembot？
4. 按钮点击权限：DM 默认双方可点；频道里默认"能看频道即可点"，要不要支持 `allowed_users`？
