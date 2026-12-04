# 组网层设计：EasyTier / Headscale — v0.1

> 房间功能（rooms-design.md）的组网后端。结论先说：**两个都做，EasyTier 先**。服务器只做"编排 + 发凭证"，数据面永远是 P2P + 自建中继，不经过我们。

---

## 1. 事实核对（2026-12-04，源码 / 文档）

| | EasyTier | Headscale |
|---|---|---|
| 许可证 | **LGPL-3**（作为独立进程调用没问题，不能静态链接进我们的二进制） | BSD-3 |
| 形态 | 单二进制 `easytier-core` + `easytier-cli`；Windows 要随包附带 DLL 与 TUN 驱动文件，装驱动需管理员 | Go 服务端，REST `/api/v1/*` + API key；客户端是 Tailscale |
| 网络 | `--network-name` / `--network-secret` 标识网络，公共节点共用；支持**全 DHCP** 自动分配；core 有 **UDP 广播分类与重写策略**（LAN 发现类游戏大概率可用，需实测） | L3，**无广播**，只能 IP 直连；内置 DERP 中继可自建（含 STUN） |
| 状态 | `easytier-cli` 输出 `ipv4 / hostname / lat_ms / loss_rate / nat_type` —— 成员状态表直接用 | 服务端 `GET /api/v1/node` 就能看在线 / IP，不依赖客户端心跳 |
| 凭证 | 网络名 + 密钥 + IP，纯计算，零控制面 | user + preauth key（可 `acl_tags` / `ephemeral` / `expiration`）+ ACL 策略 |

Headscale 的策略接口（`PUT /api/v1/policy` 还是 `/policy/set`、`acl_tags` 字段名）随版本变过，P2 第一天以部署版本的 OpenAPI 为准。

---

## 2. 架构

```
                 ┌──────────────────────── revolt-rooms crate ───────────────────────┐
                 │  Provider trait ◄── EasyTierProvider（纯计算）                     │
                 │                 ◄── HeadscaleProvider（调 Headscale API）          │
                 │  rooms_providers / rooms_networks（Mongo）                         │
                 └───────────────┬──────────────────────────────┬───────────────────┘
       join bundle（入网凭证）  │                              │ health（探测）
                               ▼                              ▼
   桌面端 ──► easytier-core sidecar | tailscale up      公共 peer 节点 / Headscale+DERP（自建）
   桌面端 ──► 心跳 {state, ip, peers[direct|relay, rtt]} ──► 房间成员状态
```

---

## 3. Provider 抽象

```rust
pub struct JoinBundle {
    pub provider: ProviderType,            // EasyTier | Headscale
    pub easytier: Option<EasyTierJoin>,    // network_name, network_secret, ipv4, peers, hostname
    pub headscale: Option<HeadscaleJoin>,  // login_server, auth_key, hostname
    pub expires_at: DateTime,
}

#[async_trait]
pub trait NetworkProvider: Send + Sync {
    async fn create(&self, room: &Room) -> Result<NetworkHandle>;
    async fn add_member(&self, net: &NetworkHandle, m: &RoomMember) -> Result<JoinBundle>;
    async fn remove_member(&self, net: &NetworkHandle, m: &RoomMember) -> Result<()>;
    /// 服务端能查就查（Headscale），查不到返回 None 交给心跳（EasyTier）
    async fn member_status(&self, net: &NetworkHandle, m: &RoomMember) -> Result<Option<MemberStatus>>;
    async fn rotate_secret(&self, net: &mut NetworkHandle) -> Result<()>;
    async fn delete(&self, net: NetworkHandle) -> Result<()>;
    async fn health(&self) -> Result<NodeHealth>;
}
```

---

## 4. EasyTier Provider（P1）

**配置**（`rooms_providers`，由 `/node add` 写入）：
```json
{ "type": "easytier", "name": "华南-1", "region": "cn-south",
  "peers": ["udp://cn1.example.com:11010", "tcp://cn1.example.com:11011"],
  "subnet_pool": ["10.127.0.0/16"], "relay": true }
```

**房间 = 网络**：`network_name = e7-room-<id>`，`network_secret = 32 字节随机`，从池里分一个 /24（`rooms_networks` 记账，释放时回收），成员 IP 依次 .2 .3 …（静态分配，保证"固定虚拟 IP"的显示；DHCP 作为备选路径）。

**Join bundle → 桌面端**：
```
easytier-core --network-name e7-room-<id> --network-secret <s>
              --ipv4 10.127.x.y/24 --hostname e7-<用户名>
              --peers udp://cn1.example.com:11010,tcp://cn1.example.com:11011
```
桌面端用 `easytier-cli`（JSON）每 30 秒读 `lat_ms / loss_rate / nat_type / 连接方式` 上报心跳；服务端不碰 EasyTier，只转发。

**隔离**：不同房间不同 secret，公共节点共用。**健康检查**：对 peers 做 UDP/TCP 握手探测 + 延迟。**销毁**：无服务端操作，房间关闭 → 成员 sidecar 退出。

**优点 / 风险**：零控制面、可内嵌、国内友好、有广播支持；风险是驱动安装权限与杀软、中继节点带宽、广播行为要实测。

---

## 5. Headscale Provider（P2）

**配置**：`{ type: headscale, name, region, url: "https://hs.example.com", api_key: <加密>, derp: "embedded" }`

**房间创建**：建 user `e7-room-<id>`；**ACL 策略全量生成**——从 DB 取所有 active 房间拼出策略，互斥锁 + 版本号防并发覆盖，整体 `PUT /api/v1/policy`：
```json
{ "acls": [
    { "action": "accept", "src": ["e7-room-A@"], "dst": ["e7-room-A@:*"] },
    { "action": "accept", "src": ["e7-room-B@"], "dst": ["e7-room-B@:*"] } ] }
```

**成员加入**：`POST /api/v1/preauthkey`（user = 房间 user，reusable=false，ephemeral=false，expiration = 房间结束 + 1h，`acl_tags` 可选）→ Join bundle → 桌面端：
```
tailscale up --login-server https://hs.example.com --authkey <key> --hostname e7-<用户名> --accept-routes --accept-dns=false
```

**状态**：服务端 `GET /api/v1/node`（在线 / IP / last_seen）+ 客户端 `tailscale status --json` 补 ping 与直连/中继。**销毁**：`DELETE /api/v1/user/e7-room-<id>`（连带节点）+ 策略重生成。

**前提与坑**：用户本机必须装 Tailscale 客户端（我们不打包 tailscaled）；国内必须自建 Headscale + 内置 DERP（STUN）在同区域，否则默认 DERP 在国外绕路；**`tailscale up` 会顶掉用户当前的 Tailscale 登录**——加入前要提示，离开时不能盲目 `tailscale logout`（设计成"仅当加入前未登录才登出"）。

**限制**：L3 无广播 → 靠 LAN 发现的游戏不可用，只能游戏里填 IP 直连。**优点**：成熟、服务端可见状态、不少玩家本来就装着 Tailscale。

---

## 6. 桌面端统一协议

```
GET /rooms/:id/members/@me/join-bundle   → JoinBundle（仅成员；密钥字段加密存储，下发走 HTTPS）
PUT /rooms/:id/members/@me/heartbeat     { state, virtual_ip, peers: [{ user, via: direct|relay, rtt_ms, loss }] }
```
状态机：`idle → joining（起 sidecar / tailscale up）→ online（cli/status 确认）→ degraded（中继或高延迟）→ offline`。游戏退出或离开房间 → 停 sidecar；Headscale 按"加入前状态"决定是否登出。

---

## 7. 配置与密钥（全部走 @systembot）

| 命令 | 作用 |
|---|---|
| `/node add easytier udp://… --name 华南-1 --region cn-south` | 加节点 |
| `/node add headscale https://… --api-key … --name 华东HS --region cn-east` | 加 Headscale 实例；API key 只在管理员与管家的私信里出现，**回复不回显**，加密落库 |
| `/node test <name>` / `/node list` / `/node disable <name>` / `/node default <name>` | 健康探测 / 列表（带按钮）/ 停用 / 默认 |

加密：新增 `REVOLT__ROOMS__SECRET_KEY`（AES-GCM）或复用 revolt-files 的加密；`rooms_providers.secret` 与 `RoomMember.credential` 都加密。

---

## 8. 数据模型增补

- `rooms_providers`{ name(唯一), type, region, config(json), secret(enc), enabled, is_default, health{ status, latency_ms, checked_at } }
- `rooms_networks`{ room_id, provider, network_name, secret(enc), subnet, provider_ref(Headscale user id) }
- `RoomMember` 增：`credential(enc)`、`state`、`peer_info`

---

## 9. 展示

成员行：`● 在线 10.127.3.2 直连 28ms` / `◉ 中继 90ms` / `○ 等待` / `○ 未连接`；房间卡片：`🟢 EasyTier · 华南-1 · 3/8`，节点不健康时卡片标黄并提示"该节点当前不可用"。

---

## 10. Spike 清单（对应阶段第一天做）

**EasyTier（P1）**：Windows 驱动安装与杀软误报；LAN 广播（帝国 / 红警 / 泰拉）是否可用；DHCP vs 静态 IP；`easytier-cli` JSON 输出与 portal 参数名；中继延迟与带宽。
**Headscale（P2）**：部署版本的策略接口形态与 `acl_tags`；DERP 自建与国内延迟；`tailscale up` 对用户现有登录的影响与恢复。
**通用**：用户本地网段冲突（10.x / 192.168.x）、多房间同时在线、房间回收与子网释放。

---

## 11. 分阶段

| 阶段 | 内容 | 估时 |
|---|---|---|
| P1 | EasyTier Provider + `rooms_networks` + `/node` 命令 + 桌面端 sidecar / 心跳 | 1–2 周 |
| P2 | Headscale Provider + 策略生成器 + 桌面端 tailscale 适配 | 1–2 周 |
| P3 | 健康检查、多地区选择、中继监控、房间卡片状态 | 1 周 |

## 12. 待拍板
1. 默认 Provider：建议 EasyTier
2. 子网池：建议 `10.127.0.0/16`，每房间一个 /24
3. Headscale 部署在哪个区域、DERP 怎么放
4. Tailscale 客户端：要求用户自装，还是安装器内置安装包
5. 是否允许用户绑定自己的 Headscale 实例（多租户）—— 建议不做
