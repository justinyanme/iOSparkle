---
status: accepted
---

# 0005. 单源零膨胀静态官网文档架构与 Agent-First 三件套交付契约

为确保官方网站与技术文档永远和代码库保持单一事实源同步、不向纯 Swift 仓库引入重型前端依赖膨胀，同时让外部开发者的编码 Agent 无需人工转译即可独立完成服务端与客户端接入，我们锁死以下站点与文档契约：

1. **单源 Markdown 与零 `node_modules` 轻量静态构建**：权威文档统一以标准英文（English）Markdown 维护在仓库 `docs/` 目录（GitHub 网页端可直接阅读，零双语同步漂移）；仓库内 `site/` 通过轻量构建脚本将首页与 `docs/*.md` 编译为纯静态目录 `site/public/`，产物同时兼容 **GitHub Pages**（零域名成本默认上线）与 **Cloudflare Workers Static Assets**（预置 `wrangler.jsonc` 支持绑定自定义域名）。
2. **7 页任务导向人类文档架构（Docs IA）**：收敛为 *Quickstart*（双 Target 与单 Target 接入及 `#if IOSPARKLE_ENABLED` 红线）、*Client SDK & Headless API*（含 `presentsAutomaticAlert = false` 原子 API 自绘指南）、*Static Feed & Channel Spec*（四文件契约与多语言 RFC 3986 编码片段）、*Self-Hosting & Private Channels*（Tier 1 静态三方案——默认首推零暴露内网托管、Tier 2 50 行动态预签名 Worker 源码模板及五大必败反模式红榜）、*CLI & App Store Audit*、*Troubleshooting*（报错诊断字典）与 *FAQ*（接入评估、真机分发常见门槛及内网/公网最佳实践问答）。
3. **Agent-First 一等公民三件套**：
   - **全站索引与原始文本镜像**：站点根目录自动产出 `/llms.txt`（精简触发指针索引）与 `/llms-full.txt`（全量规范聚合），首屏收敛为**唯一一条**指向 `/llms.txt` 的一键复制 Agent 指令栏，每个文档章节页同步暴露 `.md` 原始纯文本 URL 并提供真实复制当前章节的 `Copy .md` 按钮（杜绝多个复制按钮相互竞争）；
   - **单文件自包含 Channel 协议规范（`/agent/channel-spec.md`）**：不绑死官方 CLI、零外部跳转，内含完整 Schema、HTTP 响应头要求、带预签名特殊字符（`&`、`+`、`%2F`）的 RFC 3986 双重编码输入/输出测试向量（Test Vectors）与自检清单；
   - **官方可复用 Host App 接入 Skill（`skills/iosparkle-integrate/SKILL.md` / `/agent/host-app-skill.md`）**：兼容主流编码 Agent 技能目录，指导自动识别工程形态、配置隔离编译条件，并以对正式版归档执行 `iosparkle audit-appstore` 返回退出码 `0` 作为硬性完工判据。
4. **视觉体系与极简页面构图（原型定稿）**：
   - **主题配色（Shepherd `Graphite / Paper` 成对色系）**：采用 Shepherd 官方主题库中的 `graphite-dark`（`#111113` 钛黑底、`#1c1c1f` 表面）与 `paper-light`（`#ececea` 石纹暖纸白底、`#fcfcfb` 表面），跟随系统深浅色并配右上角太阳/月亮一键切换，将全站高饱和色彩焦点收敛于品牌图标中的暖琥珀星芒（`#f1c177` / `#985a0b`），字体仅用 `SF Pro` 与 `SF Mono`。
   - **版式与文案克制度（`Shepherd Centered`）**：顶栏严格限制在 4 个元素（品牌、`Docs`、深浅色切换、`GitHub`），全站页脚保留克制的 `FAQ` 直达链接；首页剔除全部底层编译/守护进程内部术语与嵌套卡片/套娃 Tab，采用 5 词居中标题 + 单句副标题 + 唯一 Agent 指令复制栏 + 环境底板直出真机弹窗预览 + 三段呼吸感垂直单点展示（3 行 **Host App** 接入 / 4 个 **Channel** 静态文件 / 0 字节 **App Store Audit**）；`Docs` 采用桌面 `200px` 侧栏双栏阅读器与移动端 `<details>` 折叠章节选择器。

## Considered Options

- **引入 Astro / VitePress / Next.js 等重型前端文档框架（已否决）**：为 7 页技术文档引入数百个 npm 依赖包会破坏零依赖仓库的整洁度与长期免维护性。
- **v0.1 同时维护中英双语全量技术文档（已否决）**：协议字段或 CLI 参数微调时极易出现多语种文档失步；单一英文权威规范配合现代编码 Agent 已天然支持开发者以母语交互接入。
