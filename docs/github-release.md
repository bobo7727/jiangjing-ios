# GitHub Actions → TestFlight

- [ci.yml](../.github/workflows/ci.yml)：不签名的模拟器编译和测试。PR、推到 `main`、手动都能跑，不接触任何密钥。
- [ios-testflight.yml](../.github/workflows/ios-testflight.yml)：签名并上传 TestFlight，只由 `ios-testflight/*` tag 触发。只上传，不提交任何审核。

- [screenshots.yml](../.github/workflows/screenshots.yml)：在模拟器上拍真实界面，只供送审前查看，不签名、不上传 TestFlight，和上面两条互不影响。手动触发：Actions → UI screenshots → Run workflow，或 `gh workflow run screenshots.yml --ref <分支>`；这个文件合入 `main` 之前 GitHub 不提供手动按钮，改为推 `screenshots/<名字>` tag。产物 `ui-screenshots` 保留 7 天，每个机型和语言一个文件夹。取景画面、购买状态和价格是测试数据（价格取自 `StoreKitConfig/JiangJing.storekit`，不是 App Store Connect 的实时价格）；测试画面只在 DEBUG 编译，`verify-app.py` 会拒绝含有它的真机包。

本仓库是公开的：日志和产物任何人可看，所以前两条流程都不上传 artifact；截图里没有用户数据。`codemagic.yaml` 保留备用。

## 一次性设置（仓库管理员，三项都必须在第一次推 tag 之前完成）

1. Settings → Environments → 新建 `appstore`。Deployment branches and tags 选 **Selected branches and tags**，只添加一条 **tag** 规则 `ios-testflight/*`（不要添加任何分支）。
2. 在这个 environment 里（不是仓库级 secrets）添加：

| 名字 | 内容 |
| --- | --- |
| `IOS_DIST_P12_BASE64` | Team `G7LL8HDN83` 的 Apple Distribution 证书和私钥（`.p12`，base64） |
| `IOS_DIST_P12_PASSWORD` | 该 `.p12` 的密码 |
| `IOS_PROFILE_BASE64` | `com.jiangjing.magnifier` 的 **App Store** 描述文件（base64），必须包含上面那张证书 |
| `ASC_API_KEY_P8_BASE64` | App Store Connect API 密钥 `.p8`（base64） |
| `ASC_API_KEY_ID` | 该密钥的 Key ID（首尾不能有空格或换行） |
| `ASC_API_ISSUER_ID` | Issuer ID（同上） |

用 `gh secret set <名字> --env appstore`，值从标准输入读，不写在命令行里。任何密钥、密码、`.p8`、`.p12`、描述文件都不进仓库。

3. Settings → Rules → Rulesets 新建 tag ruleset，目标 `ios-testflight/*`，限制创建、更新和删除，只有发版负责人可绕过。能推 tag 的人能改 workflow，因而能用到这些 secrets。

没有 environment 时，首次运行会自动建一个不设限的 `appstore`，所以顺序不能反。

## 发版

1. `project.yml` 里两处 `MARKETING_VERSION` 和两处 `CURRENT_PROJECT_VERSION` 改好（工程文件同步）。构建号必须大于 App Store Connect 里已有的最大值（线上是 1.1.0 (17)）。
2. 合入后打 tag 并推送，tag 必须和版本、构建号一致：`git tag ios-testflight/1.1.1-18 <提交> && git push <远端> ios-testflight/1.1.1-18`。
3. 依次跑：tag 和脚本检查（无密钥）→ 完整的 [ci.yml](../.github/workflows/ci.yml)：`swift test`、模拟器测试、两个不签名编译（无密钥）→ 密钥、证书、描述文件、构建号预检 → macOS 签名、归档、上传。任何一步失败，后面的都不会开始。
4. 等 Apple 处理完，在 TestFlight → Internal Testing 组里手动添加这个 build。
