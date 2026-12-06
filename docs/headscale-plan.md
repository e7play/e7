# Headscale（自建 Tailscale 控制面）方案与实施记录

> 状态：**已实现并本地冒烟通过**（2026-12-06，headscale v0.29.8，tailscale 1.106.4）。本文既是设计方案，也是运维手册：§9 是可以直接复制的命令。
> 上位设计：[networking-design.md](networking-design.md) §5 / §13 / §14；房间：[rooms-design.md](rooms-design.md)。

## 1. 目标与边界

- **第二个组网后端**：频道开启组网时可选 `easytier`（默认）或 `headscale`。后者的成员用 **Tailscale 客户端** 入网，控制面是**我们自己部署的 Headscale**。
- **控制面只能是我们自己的**（networking-design §13 ③、§14）：`/node add headscale` 只对管理员开放；**永远不接受用户自带的 Headscale**（成员的 Tailscale 会信任 `--login-server` 指向的控制面：它能推路由、踢人、下发 DERP）。
- **没有出口节点**：不下发 exit node / 默认路由，客户端 `--accept-routes=false --accept-dns=false`，桌面端路由守卫只放行 `100.64.0.0/10`。
- EasyTier 行为不变：`headscale.rs` 是独立的 `NetworkProvider` 实现，`easytier.rs` 未改语义。

## 2. 架构

```
 桌面端（成员电脑）                       e7 实例（docker compose）                      Headscale
 ┌──────────────────────┐   bundle    ┌──────────────┐  API v1 (Bearer key)  ┌──────────────────────┐
 │ tailscaled + tailscale│◄────────────│ api (delta)   │──────────────────────►│ headscale:8080        │
 │ --login-server ──────│─────────────│─► revolt-e7   │   user / preauthkey   │ sqlite  data/headscale│
 │  http://<login-server>│  noise 443  │   revolt-rooms │   node / policy       │ 内置 DERP + STUN 3478 │
 └──────────────────────┘             └──────────────┘                        └──────────────────────┘
```

三个地址，别混：

| 名字 | 本地开发 | 生产 | 谁用 |
|---|---|---|---|
| API url（`/node add headscale <url>`） | `http://headscale:8080`（compose 别名） | `http://headscale:8080`（同一 compose 网络） | api 容器调 Headscale API |
| 登录服务器（`--login-server`，`--login-server` 参数 / 默认 = API url） | `http://10.0.2.2:18081`（Windows 虚拟机经 10.0.2.2 到宿主机回环端口）；本机 Linux 用 `http://127.0.0.1:18081` | `https://hs.example.com`（Caddy 终止 TLS，反代 headscale:8080；另开 UDP 3478） | 成员的 Tailscale 客户端 |
| Headscale 自己的 `server_url`（config.yaml） | `http://10.0.2.2:18081` | 同登录服务器 | Headscale 生成 DERP 节点地址、校验 |

文件：
- `deploy/docker-compose.local.yml`：服务 `headscale`（镜像 `docker.io/headscale/headscale:0.29.8`，`127.0.0.1:18081→8080`、`127.0.0.1:3478/udp`，卷 `./data/headscale`，别名 `headscale`）。
- `deploy/headscale/config.yaml`：完整注释过的配置；要点：`policy.mode: database`（API 才能改 ACL）、`prefixes.v4: 100.64.0.0/10`、`dns.magic_dns: false`、`node.expiry: 0`、`unix_socket` 必须非空（否则启动失败）、内置 DERP **要求 https**（开发用 http 时该区域对客户端不可用，仍可直连）。
- 生产 Caddy（示意，TLS 证书自动）：
  ```caddyfile
  hs.example.com {
      reverse_proxy http://headscale:8080        # /api/v1, /ts2021, /key, /derp（websocket）
  }
  # + ports: "3478:3478/udp"；headscale config: server_url https://hs.example.com, trusted_proxies: [<compose 网段>]
  ```

## 3. 节点登记与密钥

命令语法（与其它 `/node add` 一样是 **flag 形式**，`@systembot` 私信里，管理员专用）：

```
/node add headscale http://headscale:8080 --api-key hskey-auth-xxxx --name 华东HS --region cn --login-server http://10.0.2.2:18081
/node list | /node show <id> | /node test <id> | /node disable <id> | /node enable <id> | /node default <id>
```
- `--api-key` 也可以直接跟在 url 后面（`headscale http://headscale:8080 hskey-auth-xxxx --name …`）。
- `--login-server` 可省略（= API url）。节点记录多了一个字段 `login_server`（model.rs）。
- **入库前先验证**：api 用这把 key 调一次 `GET /api/v1/user`，不通就**不保存**并回错误；通过则保存并回 `API 已验证（82ms）`，**不回显 key**。
- key 用 `e7::crypto`（AES-256-GCM，`E7_SECRET_KEY`）加密存 `e7_providers.secret`；rooms crate 里只在内存里拿到解密后的 key。
- 健康：`/node test` = 一次带鉴权的 API 调用（延迟即结果）；`health_loop` 每 5 分钟探测**所有**已批准节点（EasyTier 探 peer，Headscale 探 API），连续 3 次失败自动停用（和 EasyTier 一样）。
- 注意：管理员发的命令消息本身留在和管家的私信里（含 key）。key 只授予 Headscale API 权限；泄漏了就在 headscale 容器里 `headscale apikeys expire ...` 并重新 `/node add`。

## 4. 房间生命周期（rooms/src/headscale.rs）

| 步骤 | Headscale API | 我们存什么 |
|---|---|---|
| 开启组网 `PUT /channels/:id/mesh {provider:"headscale"}` | `POST /api/v1/user {name:"e7-room-<频道id小写>", displayName}` → 用户 id；随后**全量重生成 ACL**（§5） | `e7_networks`：`network_name=e7-room-…`，`provider_ref=<headscale 用户 id>`，`subnet=null`（IP 由 Headscale 分配） |
| 成员拉 bundle `PUT /channels/:id/mesh/bundle {confirm:true}` | `POST /api/v1/preauthkey {user:<id>, reusable:false, ephemeral:false, expiration: now+TTL}` | 返回 `{provider:"headscale", headscale:{login_server, auth_key, hostname}, expires_at}`；`hostname = e7-<用户id小写>` |
| 成员状态（`GET /channels/:id/mesh`） | `GET /api/v1/node?userId=<房间用户 id>` | 服务端视图覆盖心跳：有节点 → `online/offline`，`virtual_ip = 节点第一个 IPv4`（`my_ip` 同理；注册前为空） |
| 关闭组网 `DELETE /channels/:id/mesh` | 先删房间用户下**所有节点**（Headscale 拒绝删除还有节点的用户），再 `DELETE /api/v1/user/<id>`，再重生成 ACL；节点记录已被 `/node retire` 删掉时跳过控制面、只清我们的记录（频道不会卡住） | 删 `e7_networks / e7_meshes / e7_mesh_members` |
| 每 5 分钟 `reconcile` | 同一成员的多个节点只留最新/在线的那个（重装 tailscaled 后用同一 hostname 再注册会多出一个 `<hostname>-1` 节点），删掉已过期的节点；然后 `sync_policy` | — |

- **节点 → 成员映射**靠 hostname：`e7-<ulid>`。Headscale 冲突时 `name` 不变、`givenName` 变 `e7-<ulid>-1`，两者都算该成员。
- `rotate_secret`（目前没有入口）= 删光房间用户下的节点，所有人重新拉 bundle。
- 密钥 TTL：`E7_HEADSCALE_KEY_TTL_HOURS`（默认 1）。key 单次使用；`node.expiry: 0` 时节点不过期（生产可配 168h，成员到期后重新拉 bundle 即可续）。可选 `E7_HEADSCALE_EPHEMERAL=1` 让节点离线 30 分钟后自动删除（代价：离线成员从控制面消失，列表里只剩我们库里的记录）。
- 并发：ACL 重生成在 api 进程内用互斥锁串行；多实例部署时靠每 5 分钟的 `sync_policy` 自愈，丢失更新的后果是**该房间成员互不相通（fail-closed）**，不是越权。

## 5. 房间隔离（ACL）

Headscale 默认**全 tailnet 互通**，所以策略是硬要求。api 拥有该实例的策略（不要手工改，会被覆盖）：

```json
{"acls":[
  {"action":"accept","src":["e7-room-01m93macskdwefh7hj81kq96fe@"],"dst":["e7-room-01m93macskdwefh7hj81kq96fe@:*"]},
  {"action":"accept","src":["e7-room-01m93mcxjqqrphkswdvwcsgrrw@"],"dst":["e7-room-01m93mcxjqqrphkswdvwcsgrrw@:*"]}]}}
```
（以两个频道 id 小写拼出的房间为例。）生成规则：`GET /api/v1/user` 里所有 `e7-room-*` 用户，各自只能访问自己；没列出的用户一律拒绝。实测：同房间 `tailscale ping` 直连 1ms，跨房间 `no matching peer`（对端根本不下发）。

## 6. 安全与滥用

- 控制面自有、同区域（cn 的房间只配 cn 的 Headscale 节点，服务端按 region 过滤）。
- 不下发 exit node：ACL 里没有 `autogroup:internet`；客户端 `--accept-routes=false`；桌面端守卫（§7）发现 tailscale 接口上出现 `100.64.0.0/10` 之外的路由或默认路由就断开。
- preauth key：单次、默认 1 小时过期、不下发 tag；bundle 走已登录的 HTTPS API，只有服务器成员能拉。
- 节点级撤销：`remove_member` 删节点；关闭房间删用户；`reconcile` 清理重注册的孪生节点和过期节点。
- 日志：`/node add/test` 的回复、Headscale 自身日志（`docker compose logs headscale`）。
- 残留风险：用户自己装过 Tailscale 且已登录别的网络 → 入网会顶掉登录（§7 的提示与 `--force-reauth`）；多人共用一台电脑的 tailscaled 状态。

## 7. 客户端（desktop/src/native/rooms.ts）

bundle 原样从网页传进 `nativeRooms().join(bundle)`（`provider:"headscale"` + `headscale{...}`；也兼容 `provider:"tailscale"` + `tailscale{...}`）。

1. **运行时**：清单里名字为 `tailscale` 的条目，按 `kind`：
   - `tgz`（Linux 推荐）：下载 → sha256 → 解压到 `~/.e7/runtime/tailscale/<ver>/` → chmod → 给 `tailscaled` setcap（pkexec/sudo，每个版本一次，和 easytier-core 一样）。
   - `msi`（Windows）：下载 → sha256 → `msiexec /i … /qn /norestart`（UAC）→ 用 `C:\\Program Files\\Tailscale\\tailscale.exe` 和系统服务。
   - `system`（Linux 发行版包 / macOS App）：只检测 `tailscale` CLI + 守护进程是否可达，缺了给提示。
   - 版本低于条目 `min_version` 直接拒绝。
2. **启动**：`tailscaled --statedir=~/.e7/runtime/tailscale/state --socket=…/tailscaled.sock`（我们自己的套接字，不碰系统 tailscaled）；Windows 用系统服务。
3. **入网**：先 `tailscale status --json` 记录 `wasLoggedIn`（BackendState=Running 或 Self.ID 非空）；`tailscale up --login-server <url> --authkey <key> --hostname <hostname> --accept-routes=false --accept-dns=false [--force-reauth]`。
4. **状态**：`tailscale status --json` → `BackendState`、`Self.TailscaleIPs[0]` = `virtualIp`、`Peer{}` → `peers[]`（direct/relay、延迟）。
5. **离开**：`tailscale down`；若加入前**没有**登录（我们登的）再 `tailscale logout`；杀掉自己起的 tailscaled。加入前已登录的只 `down`，并提示用户需重新登录原来的网络。`before-quit` 同样处理。
6. **路由守卫**（Linux）：每 30 秒 `ip -4 route show dev tailscale0` + `ip route show default`，目的地不在 `100.64.0.0/10`（或默认路由走 tailscale0）→ 断开 + 上报。

## 8. 取舍：LAN 广播 vs 控制面可见性（docs/PLAN.md §242 的问题）

| | EasyTier（默认） | Headscale / Tailscale |
|---|---|---|
| 发现类 LAN 游戏（红警、帝国、MyDock 等靠 UDP 广播找主机） | 大概率可用（core 有广播分类/重写，需实测） | **不可用**：L3 无广播，只能游戏里填成员 IP 直连 |
| 成员状态 / IP | 靠客户端心跳 | 控制面直接可见（本实现对掉线的成员也能显示离线 + IP） |
| 控制面 | 无（可开放社区中继节点） | 必须：我们自建，国内 + 海外各一套 |
| 客户端 | 内嵌运行时，setcap / UAC 一次 | 需 Tailscale 客户端（Windows 装 MSI）；一个 tailscaled 只能登一个控制面 |
| 中继 | 公共/社区 easytier 节点 | 内置 DERP（要 TLS），同机 |

结论：**默认 EasyTier；Headscale 面向 (a) 需要 IP 直连的游戏（大多数现代作品）、(b) 本来就装着 Tailscale 的玩家、(c) 想要服务端成员在线状态的服务器。** UI 的后端下拉要写明"无广播"。

## 9. 部署与冒烟（精确命令）

```bash
cd deploy
# 1) 起控制面（首次会自动生成 noise / derp 私钥到 data/headscale）
docker compose -f docker-compose.local.yml up -d headscale
curl -s http://127.0.0.1:18081/health            # {"status":"pass"}

# 2) API key（90 天），别提交到仓库
KEY=$(docker compose -f docker-compose.local.yml exec -T headscale /ko-app/headscale apikeys create --expiration 90d | tr -d '\r' | tail -1)

# 3) 登记节点：在 @systembot 私信里（action=add，args 如下）
/node add headscale http://headscale:8080 --api-key $KEY --name 本地Headscale --region cn --login-server http://10.0.2.2:18081
/node list           # | headscale | 本地Headscale | cn | 已上线 | ok 82ms | 官方 |
/node test <id>      # 本地Headscale · http://headscale:8080 → ok 40ms

# 4) 运行时清单（桌面端下载 Tailscale；sha256 取自 pkgs.tailscale.com 2026-12-06，上线前请重新核对）
/runtime set tailscale --platform linux-x86_64 --version 1.106.4 --url https://pkgs.tailscale.com/stable/tailscale_1.106.4_amd64.tgz --sha256 b2ed0c7b6109669d690ceef57e9112a0fc24f45c5cafacdc2ae999a91d1050f1 --kind tgz --size 41759804
/runtime set tailscale --platform win32-x86_64 --version 1.106.4 --url https://pkgs.tailscale.com/stable/tailscale-setup-1.106.4-amd64.msi --sha256 9686848637e3f499532ef714bfe30709b15515f2b9a7173da95cc0ca549ac3ad --kind msi --size 172766720
/runtime set tailscale --platform linux-aarch64 --version 1.106.4 --url https://pkgs.tailscale.com/stable/tailscale_1.106.4_arm64.tgz --sha256 <自行计算> --kind tgz
/runtime min tailscale 1.80       # headscale 0.29 拒绝低于 1.80 的客户端
/runtime list

# 5) 端到端冒烟（需要 docker.io/tailscale/tailscale:latest；管理员账号 p1boss 在 E7_ADMINS 里）
HS_API_KEY=$KEY node smoke-headscale.mjs
```

`smoke-headscale.mjs` 做的事：用管理员账号走 @systembot 登记节点 → `/node test` → 建服务器/频道 → `PUT /channels/:id/mesh {provider:"headscale"}` → 校验 Headscale 里出现用户 `e7-room-<id>` 且 ACL 含该房间 → 拉 bundle → 用 bundle 的 key + hostname 起一个真实的 Tailscale 容器注册 → `GET /channels/:id/mesh` 看到 `members: online:100.64.0.x`、`my_ip` → 第二个成员加入、同房间 `tailscale ping` → `DELETE /channels/:id/mesh` 后用户与 ACL 条目消失、容器掉线。

本机 2026-12-06 完整结果（`smoke-headscale.mjs` 最后一轮，节选；节点由脚本自己登记并在结束时 `/node retire`）：
```
node_add  : 已添加 Headscale 实例 **本地Headscale92130**（cn）ID：`01M93NAZC4P7MA6JR9MF7R9FNH`，API 已验证（57ms）。API key 已加密保存，不会回显。
node_list : | `01M93NAZ…` | headscale | 本地Headscale92130 | cn | 已上线 | ok 57ms | 官方 |
node_test : 本地Headscale92130 · http://headscale:8080 → ok  56ms
enable    : 200 active provider=headscale node=本地Headscale92130 notice_lines=7 ；headscale_user=true policy_has_room=true
bundle    : provider=headscale login_server=http://10.0.2.2:18081 key_prefix=hskey-auth-V hostname=e7-01m90ybcxdd6jt90xa0pmz5rqv expires_at=… hostname_matches_user=true
client    : 容器用 bundle 注册 → 100.64.0.13 ；info members [MZ5RQV:online:100.64.0.13] my_ip=100.64.0.13
guest     : 邀请加入 200/200，bundle hostname=e7-01m93nbfc29q07rtx4b5d6wmvj → 100.64.0.14 ；tailscale ping 同房间：pong … via 172.23.0.19:36634 in 0s
info      : members [MZ5RQV:online:100.64.0.13, D6WMVJ:online:100.64.0.14] my_ip=100.64.0.14
disable   : 200 ；user_gone=true policy_gone=true ；容器 BackendState 掉线
node_retire: 已删除节点。
```
单元测试：`cd stoat && cargo test -p revolt-rooms` → 12 passed（含对 mock Headscale API 的 create → preauthkey → members_status → reconcile → delete 全流程与 ACL 内容断言）。

## 10. 上线与测试计划

1. 本地：`cargo test -p revolt-rooms`（12 个用例，含对 mock Headscale API 的 create/join/status/reconcile/delete 全流程）→ 构建 → `build-local-images.sh && up -d api` → `smoke-headscale.mjs`。
2. Windows 虚拟机：`/runtime set tailscale … msi` → 桌面端加入 headscale 频道 → UAC 装 MSI → 入网 → 看状态条 IP、成员列表；离开后 `tailscale status` 为 NeedsLogin。
3. 生产预演：Caddy TLS + `server_url` 域名 + UDP 3478；两台机器分别在 NAT 后用 DERP 中继互通；关房间后确认清理。
4. 回滚：频道设置里把后端改回 EasyTier 即可，Headscale 用户随关闭删除。

## 11. 风险 / 未决

- **一个 tailscaled 只能登一个控制面**：加入会顶掉用户已有的 Tailscale 登录；离开时不能替他登回去，只能提示。
- **无广播**：发现类游戏不可用，必须在 UI 和房间卡片上说明。
- 开发环境 http：内置 DERP 对客户端不可用（需要 TLS），NAT 后的两台机器可能连不上；生产必须 TLS。
- 多 api 实例并发开关房间时 ACL 可能短暂丢失（fail-closed，5 分钟内自愈）；Headscale 自身没有策略版本号。
- api key 经过管理员的私信消息；建议生产用单独的 Headscale 实例、定期轮换 key。
- `tailscale up` 会用 `--force-reauth` 顶掉已登录状态；macOS 只做检测不安装。
- 0.29 的 API 字段（`userId` 查询参数、JSON 策略、数字用户 id、`givenName`）都在 §12 核对过，升级 Headscale 前要重跑 `smoke-headscale.mjs`。

## 12. Headscale v0.29.8 API 事实核对（2026-12-06，本地容器实测）

| 事实 | 说明 |
|---|---|
| 鉴权 | `Authorization: Bearer <apikey>`；错 key → 401 `Unauthorized`；错误体 `{"code":2,"message":"…"}` |
| 健康 | `GET /health` → `{"status":"pass"}`（`/healthz` 是 404）；`GET /api/v1/user` 可当带鉴权的探活 |
| 用户 | `POST /api/v1/user {name, displayName}` → `{user:{id:"1",…}}`，**id 是数字字符串**；`GET /api/v1/user`；`DELETE /api/v1/user/{id}` 在还有节点时拒绝：`user not empty: node(s) found` |
| preauth key | `POST /api/v1/preauthkey {user:"<数字id>", reusable, ephemeral, expiration}`；`user` 必须是 id（用户名报 `invalid value for uint64 field`）；`aclTags` 必须以 `tag:` 开头（我们不用）；key 形如 `hskey-auth-…` |
| 节点 | `GET /api/v1/node`、`GET /api/v1/node?userId=<id>`（`?user=` 不对）；字段 camelCase：`ipAddresses`（无 /32）、`givenName`、`lastSeen`、`createdAt`、`online`、`expiry`；`DELETE /api/v1/node/{id}` → `{}`；`POST /api/v1/node/{id}/expire` |
| 命名冲突 | 同 hostname 再注册：`name` 不变，`givenName` 变 `<name>-1` |
| 策略 | `policy.mode: database`（`db` 不认）；`PUT /api/v1/policy {"policy":"<JSON 文本>"}`，**内容是 JSON（HuJSON），不是 YAML**；引用用户写 `<name>@` |
| 客户端登出 | `tailscale logout` 后节点仍在，只是 `online=false`（不自动删除/过期） |
| 配置 | `unix_socket` 必须设置；`node.expiry: 0` = 节点永不过期；`dns.override_local_dns: false` 时不需要 nameservers；内置 DERP 要求 https（`InsecureForTests:false`） |
