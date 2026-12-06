---
status: accepted
---

# 0006. 双轨示例工程、本地阴阳对照门禁、`Shepherd` 狗粮验收与本地发布契约

为在单仓内持续自证 App Store 零残留承诺、用真实生产级客户端完成上线前闭环验证，并确保从私有仓切换为公开开源项目时零隐私与品牌合规隐患，我们锁死以下交付与验收契约：

1. **双原生示例工程与本地阴阳对照回归门禁（禁用 GitHub Actions / Runner）**：
   - 在 `Examples/` 下维护两套免工具生成的最小原生 `.xcodeproj`：`Examples/DualTargetSample/`（官方一等推荐双 Target + `#if IOSPARKLE_ENABLED`）与 `Examples/SingleTargetSample/`（单 Target `DevOTA` `-O` 配置 + `Release` 配置 `EXCLUDED_SOURCE_FILE_NAMES[config=Release] = iOSparkle.o`）。
   - 本仓库永久关闭 GitHub Actions 且绝不使用任何 GitHub 托管或自建 Runner；每次变更合并前在本地通过 `./scripts/ci-verify-audit.sh` 与 `./scripts/verify-site.sh` 强制执行四重门禁：① 客户端与 CLI 全量单测（含共享 `feed.json` v1 黄金测试夹具）；② **阴性对照（必须退出码 `0`）**——先构建开发版污染共享 `DerivedData` 后再归档两套示例的正式版 `.xcarchive` 并通过 `iosparkle audit-appstore`；③ **阳性对照（必须非零报错拦截）**——对包含自更新代码的 `SampleAppDev` 归档执行 `iosparkle audit-appstore` 断言必拦截，防止审计器自身产生假阴性漏检；④ 官网静态构建与 `/llms.txt` 链接完整性检查。
2. **`Shepherd` 私有狗粮平滑迁移与四项 v0.1 验收达标线**：
   - `Shepherd` 在 `code/Project.swift` 通过私有 SSH 依赖将 `iOSparkle` 仅挂载于 `ShepherdDev` Target（复用既有 `SHEPHERD_DEV` 宏），移除内置 `DevOTAUpdater.swift` 与手写模态/场景转发代码；`Fastfile` 改用本地 `iosparkle next-build` / `publish --ssh` / `verify`（远端退役旧 `ota-publish` 脚本；首版切换时保留指向 `feed.json` 的 `meta.json` 软链/副本，使存量手机上的旧版 `Shepherd Dev` 无需打开 Safari 即可在应用内原地升级至新版）。
   - v0.1 必须全部通过：① 真机自动弹窗、`Later` 单构建抑制、设置页重装、点取消留原处、点安装保存场景恢复 + 刷盘日志 + `exit(0)` 原地升级；② `Shepherd` 正式版归档同时通过自身 `release-gate.py` 与 `iosparkle audit-appstore`；③ 空上下文 Agent 盲测（仅输入 `/agent/channel-spec.md` 与 `iosparkle-integrate` Skill 即可零追问完成接入与静态发布实现）。
3. **单仓本地签名发布流程与转 Public 四项清查清单**：
   - 发版时在本地编译 `iosparkle` macOS 通用二进制，经 `Developer ID Application` 签名与 `xcrun notarytool` 公证后随 `SHA256SUMS` 通过 `gh release create` 发布至 GitHub Release，并通过 Wrangler 将官网静态产物部署至 Cloudflare Workers Static Assets（v0.1 不额外维护独立 `homebrew-tap` 第二仓库，也不使用任何云端 CI 流水线）。
   - 切换仓库为 Public 前逐项清查：① 根目录就位 `LICENSE`（`Apache-2.0`）、`TRADEMARKS.md` 与非官方关联声明；② 全量 Git 历史扫描确认零内网 IP、零个人测试域名（如 `ota-internal.example.com`）、零凭据残留；③ 无鉴权环境实测 `https://github.com/justinyanme/iOSparkle.git` SwiftPM 拉取与官网 `/llms.txt` 可达性；④ 就位 GitHub Issues 与 Release 页面配置。
