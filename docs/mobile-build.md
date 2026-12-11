# 移动端（Android / iOS）— fork 说明与构建

> 2026-12-11 建立，都有 `upstream` 远端、本地分支 `e7`。**android/ 已推送**到自建 GitLab：`origin = ssh://git@labgf/e7/for-mobi.git`（`~/.ssh/config` 里 `Host labgf` = lab.gf:22222 + 专用密钥 `id_ed25519_labgf`；用真主机名 `lab.gf` 会拿错密钥）。ios/ 只克隆，未推送。

| 目录 | 上游 | 状态 |
|---|---|---|
| `android/` | stoatchat/for-android（Kotlin Multiplatform：Android + Desktop + `iosApp/`，Jetpack Compose，默认分支 `dev`） | **已做品牌 / 实例配置，本机已出 debug APK**（见下） |
| `ios/` | stoatchat/for-ios（旧的原生 Swift 项目，上游最后提交 2026-06） | 只克隆。iOS 请走 `android/iosApp`（KMP，和 Android 共用代码），需要 macOS + Xcode，本机无法构建 |

## Android 构建（无 root，本机已验证）

```bash
# 1. SDK（约 1.5 GB，装到仓库外）
SDK=/home/zhaishis/Projects/CODE/e7/.android-sdk; mkdir -p $SDK/cmdline-tools
curl -fsSL -o /tmp/cmdtools.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
unzip -qo /tmp/cmdtools.zip -d $SDK/cmdline-tools && mv $SDK/cmdline-tools/cmdline-tools $SDK/cmdline-tools/latest
yes | $SDK/cmdline-tools/latest/bin/sdkmanager --sdk_root=$SDK --licenses
$SDK/cmdline-tools/latest/bin/sdkmanager --sdk_root=$SDK platform-tools 'build-tools;36.0.0' 'platforms;android-37.0' 'platforms;android-37.2'
# 2. 构建配置（gitignored；模板 stoatbuild.properties.example）
cp stoatbuild.properties.example stoatbuild.properties    # build.debug.app_name=E7 Play 等已填好
# 3. 构建（JDK 27 本机可用；CI 用 temurin 21）
cd android && ANDROID_HOME=$SDK JAVA_HOME=/usr/lib/jvm/java-27-openjdk ./gradlew --no-daemon :app:assembleDebug
# 产物：android/app/build/outputs/apk/debug/app-debug.apk（applicationId chat.e7.play.debug）
```
首次 23 分钟（下依赖），之后约 3 分钟。Release：`./gradlew :app:assembleRelease`，签名走 `stoatbuild.properties` 的 `signing.*`（keystore 别进仓库，不给就是未签名）；CI（`.github/workflows/e7-android.yaml`）在 push `e7` 时出 debug APK 工件，打 `e7-v*` tag 时用仓库机密 `E7_KEYSTORE_B64` / `E7_KEYSTORE_PASSWORD` / `E7_KEY_ALIAS` / `E7_KEY_PASSWORD` 出签名 release。

## 本机构建结果（2026-12-11）
- `dist/e7-play-android-2.0.2-debug.apk`：144 MB（debug 包未压缩；release 开 minify 会小很多），包名 `chat.e7.play.debug`，应用名 E7 Play，自适应图标；dex 里 **0 个 `stoat.chat`**，API / WS / autumn / january / gifbox 全指向 e7.gg。直接 `adb install` 可装（debug 签名）。
- 去掉了 `com.google.gms.google-services` 插件（要 `google-services.json`，我们不用 FCM）。
- `app/build.gradle.kts` 加了可选 release 签名（`stoatbuild.properties` 的 `signing.*`）。

## 改了上游哪些地方（都在 `android/` 的 `e7` 分支，1 个提交）
| 文件 | 改动 |
|---|---|
| `core/model/.../data/Constants.kt` | 全部实例地址指向 e7.gg：API `https://e7.gg/api`（**没有 /0.8**：我们的 delta 按无版本前缀挂路由，网页端和 smoke 同理）、WS `wss://e7.gg/ws`、autumn / january / gifbox / 营销页 / 邀请域名 |
| `app/build.gradle.kts` | `applicationId = "chat.e7.play"`；去掉 google-services 插件；release 可选签名 |
| `AndroidManifest.xml` | 深链 / App Links 的 host 全部换成 `e7.gg` |
| `res/values/strings.xml`、`mipmap-*`、`mipmap-anydpi-v26`、`ic_launcher_background` | 应用名 E7 Play；图标由 `desktop/assets/desktop/icon.png` 生成（传统 + 自适应前景，背景 #202230） |
| `composeResources/values/strings.xml` | 英文界面字符串里的 Stoat → E7 Play（**24 个其他语言仍是 Stoat**，待做，同 web 的 W24） |
| `Weblink.kt`、`DiscoverView.android.kt` | 站内链接 / 发现页域名判断 → e7.gg |
| `.github/workflows/`、`README.md` | 删 4 个上游 workflow，加 `e7-android.yaml`；README 顶部 fork 横幅 |

## 没做 / 注意
- 其他 24 种语言的文案里仍是 Stoat；登录页的「服务条款 / 隐私 / 社区准则」链到 `https://e7.gg/terms|/privacy|/aup`（实例上还没有这些页面）
- 没有在真机 / 模拟器上跑过（本机无 Android 模拟器）；首个 APK 装上后要看：登录、WS 连接（`wss://e7.gg/ws`）、文件上传（`/autumn`）、GIF（`/gifbox`）
- 推送 / Google 服务：上游用 FCM，本 fork 没配置，通知在 Android 上不可用——需要另做（自托管 FCM 或 UnifiedPush）
- iOS：`android/iosApp` 需 macOS；品牌点同上（共享代码里的 Constants.kt 已改）
