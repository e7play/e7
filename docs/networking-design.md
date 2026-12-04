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


---

## 13. 合规硬约束：不能变成翻墙工具（2026-12-04 决定）

虚拟局域网天然有"把流量送去别处"的能力，所以下面四条是**硬约束**，不是建议：

| # | 约束 | 怎么落实 |
|---|---|---|
| 1 | **没有出口节点** | 永远不下发 exit node / 默认路由：Headscale 策略里不出现 `autogroup:internet` 和 exit node 授权，`tailscale up` 不带 `--exit-node` 且 `--accept-routes=false`；EasyTier 不启用 `--proxy-networks`，客户端只应看到房间的 /24 |
| 2 | **房间与区域绑定，节点不跨境混用** | `Room.region`（`cn` / `intl`）在创建时定死；join bundle 里**只含该区域的 peers**；国内房间只用国内节点，海外房间只用海外节点。国内用户和海外用户不能进同一个房间——这是产品上要明说的取舍 |
| 3 | **控制面只能是我们自己的** | 成员加入时信任的是控制面：Headscale 能给每台成员机器推路由（含 0.0.0.0/0），EasyTier 的节点持有者能当中间人 / 做流量分析。所以 Headscale 实例**永远不接受用户自带**；EasyTier 的"社区节点"若将来开放，只能是同区域的**中继 peer**，经管理员审批，且不含出口能力 |
| 4 | **客户端自己兜底** | 启动器加入后轮询路由表（`easytier-cli route` / `tailscale status`），发现房间 /24 之外的路由（尤其默认路由）立即断开并上报；心跳里带路由摘要，服务端异常即标红房间、通知管理员 |

合规配套：用户协议写明"仅用于游戏局域网联机，禁止作为跨境信道"；实名（手机号）；节点与房间操作日志留存 ≥ 6 个月；`/room close` + 封禁作为处置手段。

### 部署形态（国内 + 海外）

```
                 e7 实例（国内，备案域名）
   ┌───────────────┴───────────────┐
   ▼                               ▼
区域 cn（默认）                  区域 intl
 EasyTier 公共节点 ×2（电信/联通）   EasyTier 公共节点 ×1-2（新加坡/美西）
 Headscale（内置 DERP，同机）        Headscale（内置 DERP，同机）
```
- `rooms_providers` 每条带 `region`；房间创建时选区域，默认 `cn`；系统按区域挑默认 Provider
- 带宽：EasyTier 中继与 DERP 都是出口流量按量计费，国内节点要监控并限速（`max_members`、每房间带宽告警）
- 海外节点只服务海外房间，不出现在国内房间的候选里（服务端过滤，不是 UI 隐藏）

### 进入房间时提示下载
网页端没有 TUN 权限，点「加入组网」时：
1. 先尝试深链 `e7://room/<id>/join`（已装桌面端则直接唤起）
2. 1.5 秒内无响应 → 弹窗「需要桌面客户端」：Windows 下载按钮（macOS / Linux 占位）、复制深链、"桌面端包含 EasyTier 运行时，Headscale 房间还需要 Tailscale"
3. 房间卡片上标出「需桌面端」，成员列表里未连接的成员显示「未装客户端 / 等待中」

## 14. 关于"自带 Headscale / EasyTier"（回答）

- **Headscale：不建议，而且按第 13 节应该是禁止**。成员的 Tailscale 会信任 `--login-server` 指向的那个控制面：它能推任意路由（包括 0.0.0.0/0）、踢人、下发 DERP 配置。让用户把自己的 Headscale 绑进来，等于让所有成员信任一个我们审计不了的控制面——既是安全问题（恶意控制面 = 成员机器被当出口 / 被监听），也是合规问题（控制面在境外就是现成的跨境信道）。此外还有：我们要存用户的 API key、服务端要去请求用户给的 URL（SSRF）、各版本策略接口不一致、成员体验无法保证。
- **EasyTier：可以做"社区节点"，但只能当中继**。EasyTier 没有控制面，节点只是会合 / 中继；网络由我们生成的 name + secret 决定，恶意节点最多做流量分析和阻断，不能推路由。所以风险小得多。条件：同区域、管理员审批、只出现在 `peers` 列表里、第 13 节第 4 条的路由兜底照样生效。v1 不开放，v2 用 `/node add --community` 加。

### 评估过但不采用：Tailscale 官方控制面

用 login.tailscale.com 代替自建 Headscale（API 发 auth key / 打 tag / 写 ACL）技术上可行，但：控制面与 DERP 在境外（违反第 13 节 ③，国内可用性差）；成员机器成为我们 tailnet 的设备（免费 3 用户 / 100 设备，之后按用户计费，成本模型不成立）；成员机器元数据上报境外控制台；所有房间挤在一个 tailnet、我们是全体玩家的管理员。Tailscale 路线固定为**自建 Headscale（国内 + 海外各一套）**。对想用自己 Tailscale 的玩家不提供编排，最多提供"手动模式"指引。

已定：默认 EasyTier；国内 + 海外双区域部署；进入房间提示下载。

---

## 15. 运行时分发：EasyTier / Tailscale 客户端从官方渠道下载（2026-12-04 决定）

不内嵌二进制。启动器按服务端下发的**运行时清单**从官方渠道下载、校验、切换版本；清单由管理员通过 @systembot 维护。

### 数据模型
```
runtimes { name: easytier|tailscale, platform: win32-x64|darwin-arm64|linux-x64|…, version,
           url, sha256, size?, kind: zip|msi|pkg|deb, min_version, updated_by, updated_at }
runtime_history { 同上 + replaced_at }   // 可回滚
```

### 命令
```
/runtime set easytier --platform win32-x64 --version 2.6.4 --url <官方 release> --sha256 <64hex>
/runtime set tailscale --platform win32-x64 --version 1.86.0 --url https://pkgs.tailscale.com/stable/tailscale-setup-1.86.0-amd64.msi --sha256 …
/runtime min easytier 2.6.0        # 低于此版本禁止入网
/runtime list                        # 表格 + [测试下载] [回滚]
/runtime rollback easytier
```
服务端校验：URL 域名白名单（可用环境变量 `E7_RUNTIME_URL_EXTRA` 追加镜像前缀，如 ghfast.top——安全前提是哈希从官方 release 页抄、启动器校验；GitHub 的 release API 会给出每个资产的 `digest: sha256:…`，可直接核对；github.com/EasyTier/EasyTier/releases、pkgs.tailscale.com、tailscale.com）；sha256 格式；可选 HEAD 可达性检查；机器人回显哈希前 12 位供核对。

### 启动器更新流程
```
启动 / 加入房间前 → GET /e7/runtime/manifest?platform=…
  本地无        → 下载到临时目录 → 校验 sha256 → 解压/安装 → 切 current 指针
  清单 > 本地   → 后台预下载，下次加入前提示；离开房间后才切换
  本地 < min    → 硬拦：弹窗 + 一键更新
```
规则：① 房间进行中只下载不切换；② sha256 是硬门槛；③ Tailscale 只检查"已安装且 ≥ min"，不主动升级（交给它自己的自动更新）。

### 平台差异（先 Windows）
| | EasyTier | Tailscale |
|---|---|---|
| 形态 | 官方便携 zip（core / cli / DLL / TUN 驱动） | 官方 MSI（系统服务） |
| 安装 | 解压到 ~/.e7/runtime/easytier/<version>/；首次运行装 TUN 驱动需 UAC 一次 | 已装则跳过；未装静默安装 /quiet 需管理员 |
| 升级 | 换目录、切指针 | 不动 |
| 退出房间 | sidecar 退出，文件保留 | 不动 |

启动器自身更新走 electron-updater（独立于运行时清单）；清单接口可加 `min_launcher` 做启动器最低版本提示（后续）。

---

## 16. Linux 优先：平台矩阵与权限模型（2026-12-04 决定，开发机是 Arch Linux）

支持顺序：**Linux（开发机 + 第一批用户）→ Windows（大众玩家）→ macOS**（三平台完整方案见第 17 节）。所有 sidecar / 权限 / 打包逻辑从第一天就按两套平台写，不能先 Windows 再补。

| | Linux | Windows |
|---|---|---|
| TUN 权限 | `/dev/net/tun` + `CAP_NET_ADMIN`：给 `easytier-core` 二进制 `setcap cap_net_admin,cap_net_raw+eip`（**每个版本一次**），之后普通用户直接跑。首次授权用 `pkexec` 跑我们带 polkit 策略的小 helper（deb / flatpak 安装时带 .policy）；无 polkit 环境（zip 手动安装）退化为一次性 `sudo setcap` 提示 | wintun 驱动安装，UAC 一次 |
| Tailscale | 发行版包（Arch：`pacman -S tailscale` + `systemctl enable --now tailscaled`）。我们**只检测不安装**：`tailscale` CLI 存在且 `tailscale status` 能连上 daemon；缺了给发行版指引；daemon 没起来提示 `systemctl` 命令 | 官方 MSI 静默安装（管理员） |
| 运行时清单 | EasyTier：官方 `easytier-linux-x86_64-vX.zip`，kind `zip`，解压到 `~/.e7/runtime/easytier/<ver>/` + chmod + setcap；Tailscale：kind `system`（不下载） | EasyTier `zip`；Tailscale `msi` |
| 路由兜底 | `ip route show table all` / `easytier-cli route` | `route print` / `easytier-cli route` |
| 启动器打包 | for-desktop 现成 maker：**deb / flatpak**；Arch 用 PKGBUILD 或 zip + 手装 `.desktop` | squirrel（安装包 + 自动更新） |
| 深链 `e7://` | `.desktop` 里 `x-scheme-handler/e7=`（deb / flatpak 自动；手动安装要自己写） | 注册表（`setAsDefaultProtocolClient`） |
| 启动器自动更新 | Linux 先不做（electron-updater 对 deb / AppImage 支持有限），走包管理 | squirrel 自动更新 |

### 开发与测试约束
- 开发沙箱**没有 `/dev/net/tun`**：真实组网（打洞、中继、广播、游戏联机）必须在正常 shell 里由你实测；我这边用 `easytier-core --no-tun` 验证 peer 握手与 `easytier-cli` 解析
- CI：Headscale 可在本机 Docker 跑；EasyTier 公共节点也可本地起 `--no-tun` 做协议级测试
- 每条 Linux 特有路径（setcap / polkit / tailscaled 检测 / .desktop）都要有对应 Windows 实现，用一个 `PlatformAdapter` 抽象：`installRuntime()` / `ensurePrivilege()` / `detectTailscale()` / `registerDeepLink()` / `readRoutes()`

---

## 17. 全桌面平台矩阵：Linux / Windows / macOS（2026-12-04 决定）

三个平台**从第一天都按完整方案设计**（macOS 不再是占位），实现顺序 Linux → Windows → macOS 由 `PlatformAdapter` 保证不会互相污染。SteamOS / Steam Deck 见末尾。

| | Linux | Windows | macOS |
|---|---|---|---|
| TUN 机制 | `/dev/net/tun` + `CAP_NET_ADMIN` | wintun 驱动 | 内核 `utun`，但**创建 utun 需要 root**，没有 Linux 那种文件 capability |
| EasyTier 提权 | `setcap` 一次（每版本）+ `pkexec`/sudo 授权 | 驱动安装，UAC 一次 | 两条路：**A. 特权 helper**（`SMAppService` / `SMJobBless` 装一个 launchd 守护进程，管理员密码一次，之后 launcher 通过 XPC 让它启停 `easytier-core`）——不需要 App Store 权限，Developer ID 签名 + 公证即可；**B. Network Extension**（把 EasyTier 核心做成 PacketTunnelProvider）——体验最好，但要 Apple 开发者计划的 Network Extension 权限（$99/年 + 审核），排到后期。**v1 走 A** |
| Tailscale | 发行版包 + `tailscaled`，只检测 | 官方 MSI，静默安装 | 官方 App（App Store 或独立 pkg，本身就是 Network Extension），**只检测**；CLI 在 `/Applications/Tailscale.app/Contents/MacOS/Tailscale`，需要用户在 App 里"Install CLI"或我们用完整路径调用 |
| 运行时清单 | EasyTier `linux-x86_64` / `linux-aarch64` zip + setcap；Tailscale `kind: system` | EasyTier `windows-x86_64` zip；Tailscale `msi` | EasyTier `macos-aarch64` / `macos-x86_64` zip（`kind: zip`，无 setcap，提权交给 helper）；Tailscale `kind: system` |
| 路由兜底 | `ip route` | `route print` | `netstat -rn` |
| 启动器打包 | deb / flatpak（for-desktop 现成 maker） | squirrel 安装包 + 自动更新 | **maker-zip（现成）+ 加 maker-dmg**；electron-updater 在 macOS 可用（zip + latest-mac.yml） |
| 深链 `e7://` | `.desktop` `x-scheme-handler` | 注册表 | `Info.plist` `CFBundleURLTypes`（packagerConfig.extendInfo 声明，`setAsDefaultProtocolClient` 才生效） |
| 签名 / 信任 | 不需要（Flatpak 走 Flathub 签名） | **EV/OV 代码签名证书**，否则 SmartScreen 拦 | **Developer ID + 公证（notarization）**，$99/年；不签的话用户要手动绕 Gatekeeper，而且 helper 安装会失败 |
| 自动更新 | 先走包管理 | squirrel | electron-updater（macOS 是三者里支持最好的） |

### 对清单与命令的影响
- **EasyTier 官方 release 没有 macOS 资产**（2026-12 核对 v2.6.4：只有 linux / windows 等），macOS 的运行时要么我们自己从源码构建（LGPL 允许，产物放我们自己的域名并加进白名单），要么用社区构建 + 官方无哈希时的签名校验；P3 决定
- `runtimes.platform` 取值固定为：`linux-x86_64` / `linux-aarch64` / `win32-x86_64` / `darwin-x86_64` / `darwin-arm64`
- `/runtime set` 按 `--platform` 逐条录；同名的 `min_version` 全平台一致
- Tailscale 在 Linux 和 macOS 都是 `kind: system`：启动器只做"已安装 + daemon 可达"检测，缺了给对应指引

### `PlatformAdapter` 接口（启动器内部）
```ts
interface PlatformAdapter {
  installRuntime(manifest): Promise<RuntimeInstall>;   // 下载 / 校验 / 解压或安装
  ensurePrivilege(binary): Promise<void>;               // Linux setcap+pkexec | Windows 驱动 | macOS helper 安装/启动
  detectTailscale(): Promise<{ cli: string; daemon: boolean; version?: string }>;
  startSidecar(room, bundle): Promise<SidecarHandle>;   // macOS 经 XPC 让 helper 起进程
  stopSidecar(handle): Promise<void>;
  readRoutes(): Promise<RouteEntry[]>;                   // 第 13 节路由兜底
  registerDeepLink(scheme): Promise<void>;
}
```

### SteamOS / Steam Deck（Arch 不可变根）
只能装 Flatpak；Flatpak 内拿不到 `CAP_NET_ADMIN`，也装不了 Tailscale → **组网功能不可用**，启动器在 Deck 上退化为纯聊天客户端 + 房间"手动模式"指引。文档与商店页要明说。

### 签名与账号（运营前置条件，和代码无关但要早办）
Windows EV 证书（1–3 周）、Apple Developer Program（1–2 天，公证要等）、Linux 无。

---

## 18. 社区节点（P1，直接上线；2026-12-05 决定）

**事实**（EasyTier README）：共享节点就是一个普通 `easytier-core` 实例（`sudo easytier-core --network-name X --network-secret X`，无需 IPv4）；任何房间把 `-p tcp://<节点>:11010` 加进 peers 即可，P2P 失败时经它中继。一个节点可同时服务无数房间；节点手里没有房间 secret → 当不了出口、读不到内容。**没有控制面**（与 Headscale 的本质区别），所以可以开放给社区。

### 模型（`rooms_providers` 的子集）
```
{ community: true, owner: <user_id>, status: pending | approved | disabled | rejected,
  type: "easytier", name, region, peers: ["udp://ip:11010", "tcp://ip:11011"],
  mesh: { network_name: "e7-node-<id>", network_secret: <enc> },   // 我们签发的中继网凭证
  bandwidth?: "100M", health: { status, latency_ms, geo?, checked_at }, quota: 每用户 ≤ 3 }
```

### 流程
1. 贡献者（任何人，私信 @systembot）：`/node offer udp://1.2.3.4:11010 --name 华南-社区A --region cn [--bandwidth 100M]`
   → 机器人回：node_id、专属 `--network-name e7-node-<id> --network-secret <随机>`、完整命令模板、systemd 一键安装指引（官方有 oneclick 脚本）；状态 `pending`
2. 管理员：`/node test <id>`（服务器从**同区域**探测点加入该节点做握手，报延迟 + IP 归属）→ `/node approve <id>` / `/node reject <id> [原因]`
   → 批准后进入该区域 peer 池；**跨区一律拒**（防翻墙 ②）
3. 运行期：crond 每 5 分钟探测 `approved` 节点，连续 3 次失败 → `disabled` 并私信通知贡献者；`/node update <id> --peers …` 改地址 → 回 `pending`；`/node retire <id>` 下线
4. 房间 `join bundle`：本区域 `approved && healthy` 的节点，**官方优先**，最多 4 个 peers；房间卡片显示「社区节点 by @xxx」

### 安全与限制
- 贡献者拿不到任何房间的 name/secret；启动器路由兜底（`13 ④）照常；成员流量由 EasyTier 加密，中继只见元数据（Spike 抓包确认）
- 中继网凭证由我们签发，轮换官方 mesh secret 即可整体吊销
- `/node test` 必须在 `approve` 之前成功过（机器人强制）
- 待拍板：社区节点排行榜 / 展示位；是否要求贡献者实名；每区域社区节点上限

## 12. 待拍板（剩余）
1. 子网池：建议 `10.127.0.0/16`，每房间一个 /24
2. Tailscale 客户端：要求用户自装，还是安装器内置安装包
3. ~~海外节点放哪~~ 已定：由管理员指定