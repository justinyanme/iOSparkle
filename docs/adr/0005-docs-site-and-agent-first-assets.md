---
status: accepted
---

# 0005. 单源零膨胀静态官网文档架构与 Agent-First 三件套交付契约

为确保官方网站与技术文档永远和代码库保持单一事实源同步、不向纯 Swift 仓库引入重型前端依赖膨胀，同时让外部开发者的编码 Agent 无需人工转译即可独立完成服务端与客户端接入，我们锁死以下站点与文档契约：

1. **单源 Markdown 与零 `node_modules` 轻量静态构建**：权威文档统一以标准英文（English）Markdown 维护在仓库 `docs/` 目录（GitHub 网页端可直接阅读）；仓库内 `site/` 通过轻量构建脚本将首页与 `docs/*.md` 编译为纯静态目录 `site/public/`，产物同时兼容 **GitHub Pages**（零域名成本默认上线）与 **Cloudflare Workers Static Assets**（预置 `wrangler.jsonc` 支持绑定自定义域名）。
2. **人类阅读层英 / 简 / 繁三语静态预渲染**：英文 `docs/<slug>.md` 是唯一权威源，简体与繁体中文译本一一对应地存放在 `docs/zh-Hans/<slug>.md` 与 `docs/zh-Hant/<slug>.md`（`Channel`、`Feed`、`Host App`、`App Store Audit` 保留英文原词，繁体采用地道台湾技术用语而非逐字转换）。构建期输出三棵完整语言树：英文驻留根路径 `/`（`<html lang="en">`），简体与繁体分别位于 `/zh-hans/` 与 `/zh-hant/`（`lang="zh-Hans"` / `lang="zh-Hant"`），各自包含首页、文档总览、七章页面与该语种的原始 `.md` 副本；根路径永不依据浏览器语言或历史偏好自动跳转。全部链接为相对路径，品牌、`Docs`、侧栏与文内章节链接始终留在当前语种树内，样式资源、`LICENSE` 与 `TRADEMARKS.md` 只保留根级单份。`site/verify.py` 在 `/` 与 `/iOSparkle/` 两种挂载下核验三语产物、原始镜像字节一致、每章三语代码块数量与语言标签一致、链接与锚点零失效，以及语言菜单在三语同一页面间互跳。
3. **7 页任务导向人类文档架构（Docs IA）**：收敛为 *Quickstart*（双 Target 与单 Target 接入及 `#if IOSPARKLE_ENABLED` 红线）、*Client SDK & Headless API*（含 `presentsAutomaticAlert = false` 原子 API 自绘指南）、*Static Feed & Channel Spec*（四文件契约与多语言 RFC 3986 编码片段）、*Self-Hosting & Private Channels*（Tier 1 静态三方案——默认首推零暴露内网托管、Tier 2 50 行动态预签名 Worker 源码模板及五大必败反模式红榜）、*CLI & App Store Audit*、*Troubleshooting*（报错诊断字典）与 *FAQ*（接入评估、真机分发常见门槛及内网/公网最佳实践问答）。
4. **Agent-First 一等公民三件套（单一英文权威源）**：
   - **全站索引与原始文本镜像**：站点根目录自动产出 `/llms.txt`（精简触发指针索引）与 `/llms-full.txt`（全量规范聚合），二者只由英文源生成且只保留根级单份，不产出任何语种副本；首屏收敛为**唯一一条**指向根级 `/llms.txt` 的一键复制 Agent 指令栏（简繁首页复制对应语种的自然短句，例如「阅读 <url> 并帮我配置好 iOSparkle。」，仍指向英文索引，由 Agent 跟随用户语言开展访谈），每个文档章节页同步暴露当前语种的 `.md` 原始纯文本 URL 并提供真实复制当前章节的 `Copy .md` 按钮（杜绝多个复制按钮相互竞争）；
   - **单文件自包含 Channel 协议规范（`/agent/channel-spec.md`）**：不绑死官方 CLI、零外部跳转，内含完整 Schema、HTTP 响应头要求、带预签名特殊字符（`&`、`+`、`%2F`）的 RFC 3986 双重编码输入/输出测试向量（Test Vectors）与自检清单；
   - **官方可复用 Host App 接入 Skill（`skills/iosparkle-integrate/SKILL.md` / `/agent/host-app-skill.md`）**：兼容主流编码 Agent 技能目录，指导自动识别工程形态、配置隔离编译条件，并以对正式版归档执行 `iosparkle audit-appstore` 返回退出码 `0` 作为硬性完工判据。
5. **视觉体系与极简页面构图（原型定稿）**：
   - **主题配色（Shepherd `Graphite / Paper` 成对色系）**：采用 Shepherd 官方主题库中的 `graphite-dark`（`#111113` 钛黑底、`#1c1c1f` 表面）与 `paper-light`（`#ececea` 石纹暖纸白底、`#fcfcfb` 表面），跟随系统深浅色并配右上角太阳/月亮一键切换，将全站高饱和色彩焦点收敛于品牌图标中的暖琥珀星芒（`#f1c177` / `#985a0b`），字体仅用 `SF Pro` 与 `SF Mono`。
   - **社交分享卡片、SEO 与隐私友好统计**：通过 `site/render_assets.py` 预渲染英 / 简 / 繁三语 `1200×630` `Graphite` Open Graph 卡片（`assets/og-*.png`）以及 `180×180` `apple-touch-icon.png` 和 `32×32` `favicon.png`；全站 27 个页面输出 `canonical`、Open Graph / Twitter Card 元数据、根目录 `robots.txt` 与含多语 `hreflang` 的 `sitemap.xml`，并接入隐私友好统计 Plausible（`stat.xyzrank.com`）。
   - **版式与文案克制度**：顶栏严格限制在 5 个元素（品牌、`Docs`、语言切换器、深浅色切换、`GitHub`），全站页脚保留克制的 `FAQ` 直达链接。语言切换器采用原型分支 `prototype/i18n-navbar` 定稿的 **Variant A 紧凑胶囊下拉**，与 `GitHub` 胶囊等高（`min-height: 44px`）的原生 `<details>` 触发器内含 16px 地球图标、当前语种短标 `EN` / `简` / `繁` 与下拉箭头。右对齐浮层以原生自称列出 `English`、`简体中文`、`繁體中文`（当前项带勾号与 `aria-current`），每项链接到同一页面的目标语种并保留显式 `?theme=` 参数。脚本增强外部点击与 `Esc` 收起并归还焦点。`scripts/verify-site.sh` 实测 `390px` 窄屏下顶栏五项单行、零横向滚动且浮层完整落在视口内。
     首页首屏采用与顶栏对齐的桌面双栏栅格，左栏保留短标题、单句副标题和唯一 Agent 指令复制栏，右栏展示上半机身渐隐裁剪预览。中等视口采用居中单列，窄屏采用无外框的圆角应用窗口。预览展示 `Developer Updates` 的已安装构建分组与下方毛玻璃 `UIAlertController` 更新弹窗，三语界面标签复用客户端 `Strings.swift`。首屏下方先说明 Agent 接入对项目的三项影响（开发版独立 Bundle ID、开发版框架与更新设置、首次网页安装及后续 App 内更新），并单独说明 Agent 会检查 App Store 上架包。随后依次展示 3 行 **Host App** 接入、4 个 **Channel** 静态文件与 0 字节 **App Store Audit**。`Docs` 采用桌面 `200px` 侧栏双栏阅读器、移动端 `<details>` 折叠章节选择器，并在每章末尾配三语自适应的「上一章 / 下一章」翻页导览栏。

## Considered Options

- **引入 Astro / VitePress / Next.js 等重型前端文档框架（已否决）**：为 7 页技术文档引入数百个 npm 依赖包会破坏零依赖仓库的整洁度与长期免维护性。
- **v0.1 同时维护中英双语全量技术文档（已修订）**：Agent 机器层仍坚持单一英文权威规范，协议字段或 CLI 参数只在一处演进；人类阅读层改为英 / 简 / 繁三语静态预渲染，以构建期三语代码块对称、锚点与互链校验拦截译本失步。
- **客户端脚本运行时替换词条或只汉化首页壳层（已否决）**：会造成首屏语言闪烁、无法分享特定语种章节链接，且从中文首页进入文档时回退为英文。
- **平铺三段式语言按钮（Variant B）与纯图标圆钮（Variant C）（已否决）**：前者在 `390px` 下单键仅 `28–30.6px` 宽，触控热区不足；后者收起态看不出当前语种。
