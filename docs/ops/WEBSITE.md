# MuseTerm 英文官网与 Ops 收款准备

1.298.0 · Build 485 · 2026-12-31 · [原生授权现状](DASHBOARD.md)

## 官网与审核

### 搜索和访问统计

Search Console 使用 museterm.app 网域资源。保留 Cloudflare 根域 Google 验证 TXT。Railway 打包时生成 [站点地图](https://museterm.app/sitemap.xml)、robots.txt 和 canonical，首页使用根路径，其他页面采用站内链接使用的 .html 地址。示例报告添加 noindex。

官网发布包共 27 个 HTML 页面，26 个参与站点地图。首页、英文指南、产品与政策页通过 HTML 链接互通。独立播放页提供时间说明，视频站点地图和 VideoObject 共用公开 MP4 和海报。替换视频时同步核对片长、首次公开日期及时间说明。无需手填每次部署的修改日期。备用 Railway 域名响应带 noindex。

| 搜索意图 | 主要页面 | 访客下一步 |
| --- | --- | --- |
| Mac SSH terminal、AI coding terminal | / | 下载、安装或观看接管演示 |
| Import SSH config、jump host | /help-ssh-config.html | 检查导入目标和跳板机 |
| SSH local port forwarding Mac | /help-port-forwarding.html | 验证端口与监听位置 |
| Claude Code terminal MCP | /help-claude-code.html、/terminal-handoff.html | 注册、只读验证、交还控制 |
| Linux server health checklist | /help-linux-checklist.html | 解读结果、体验 Ops 示例 |
| Mac terminal comparison | /help-compare.html | 按实际工作流对比 iTerm2、Warp 和 Termius |
| Codex MCP terminal | /help-codex.html | 注册本地 CLI 并测试只读访问 |
| Docker、Nginx、OpenSSL 排查 | /help-docker.html、/help-nginx.html、/help-tls.html | 验证服务与证书状态 |
| Linux load、certificate renewal | /help-tools.html | 使用不上传输入的计算器 |
| Mac SSH 安装 | /help-start.html、/help-start-ja.html、/help-start-de.html | 每个语言版本使用独立规范网址，hreflang 双向关联 |

### 站外入口与转化

统计只接受 `tools/ops/analytics.js` 中登记的公开活动标签。链接必须包含 `utm_source`、`utm_medium`、`utm_campaign`，可选 `utm_content` 和 `utm_term`。五个字段中有重复或未登记的值时整组丢弃。请勿写入个人标识、搜索原文或凭据。自然发布和单独的付费素材应使用不同链接，分别标注 `social` 和 `paid_social`。同一个链接的自然和付费流量无法自动拆分。

访客同意后，当前标签页中最近一次有效活动在 30 分钟内用于站内访问和下载点击。Umami 查看 UTM 并按活动筛选下载事件。在 GA4 查看手动广告系列维度和下载事件，注意会话归因与逐事件统计有差异。只统计可观测的点击，不推断下载完成或安装。

首批入口为 [83d](https://83d.me/zh/products/museterm)、[WillDeep 教程](https://willdeep.com/guide/mac/09-panels)、[Torows](https://torows.com/en)、[some.im](https://some.im/zh/apps/museterm)、[Homebrew](https://github.com/niuwoai/homebrew-tap/blob/main/Casks/museterm.rb) 和 [GitHub](https://github.com/niuwoai/museterm)。产品安装命令沿用第三方 Tap，不表示收录于 Homebrew 官方 Cask 库。

同意统计后，GA4 只接收许可名单内来源的站点根地址。浏览器或来源站可能不发送来源，无法区分的访问保留未知。下载按钮事件为 `museterm_download_click`，只代表点击。按着陆页和来源对比“发生点击的会话数 / 有效同意统计的会话数”，不能据此推断安装或付费。计算器、交互演示和报告页不采集事件。

每周查看 Search Console 的网页索引、视频索引和搜索效果，按网页、查询、国家和设备细分。先检查抓取错误、Google 选定的规范网址、已发现但未编入索引的页面。积累数据后比较前后 28 天同一查询和页面的展示、点击、点击率和排名，再决定补充哪类实例。仅在有足够展示时评估标题。GA4 只覆盖同意统计的访客，不能用其访问数推算收录量。

GA4 使用独立 MuseTerm 账号的 MuseTerm Website 数据流，报表按北京时间和美元显示。公开衡量 ID 在 tools/ops/analytics.js 中。访客允许后才加载 Google 代码，Cookie settings 可撤回。禁用增强型衡量与广告功能。交互演示、报告和计算器保留本地脚本限制。离线和沙盒包不加载统计。发布后用干净浏览器检查拒绝、允许、撤回和实时报告。

[英文官网](https://museterm.app/)使用 Railway 的 museterm 项目、production 环境、website 服务和端口 8080。Cloudflare 为根域及 www 设置各自的 CNAME 和所有权验证 TXT，使用仅 DNS 模式。Railway 分别签发证书，Nginx 将 www 永久重定向到根域并保留路径与查询参数。绑定变更后复测 /help.html 与 /healthz。稳定版公开下载为 1.298.0，包含 Ops 预览及本地试用，真实收款保持关闭。

Cloudflare Email Routing 将 support、billing、privacy 三个地址转发至同一已验证收件箱。这里只配置收信。保留 Cloudflare 管理的 MX、SPF 和 DKIM 记录，发信服务另行配置。变更目标邮箱时先验证新目标。

| 目标 | 入口与结果 | 公开页面 |
| --- | --- | --- |
| 安装与 SSH | 下载稳定版、检查本地目录与 SSH 指纹，验证主机名 | /help-start |
| 巡检 | 示例数据展示告警、重复、恢复与超时，原生预览需已有 SSH 配置 | /help-checks |
| 调度与报告 | 客户分组、后台授权、错过检查与导出 | /help-schedules |
| 订阅与退款 | 预览试用、激活、释放名额、取消续费、退款 | /help-billing、/refunds |
| 数据和条款 | 诊断报告默认状态及删除、第三方服务、数据权利、订阅交付与使用限制 | /privacy、/terms |

[帮助文档](../help/README.md)与[政策](../legal/privacy.md)由 Markdown 生成，安装指南另提供日文和德文。终端复用真实窗口截图及录屏。巡检使用交互示例和报告；原生 Ops、购买和故障状态没有另录截图。发布前复核版本、截图和最新安装包。官网不包含任何沙盒支付链接、签名凭据或订阅服务状态。

提交审核前按 [Creem 清单](https://docs.creem.io/merchant-of-record/account-reviews/account-reviews)核实以下事项。

1. 验证自有域名的 HTTPS、主站、定价、演示、政策和下载。
2. 核实 support@museterm.app 收发与三工作日内响应能力。网站、Mac 订阅页、Creem Business Details 和收据地址保持一致。
3. 提供实际可交付的 Ops 安装包，实测授权、续费与取消。正式店铺独立配置商品、密钥、自助门户和支持渠道，复核经营主体与适用地区的消费者权利和隐私要求。
4. 审核时明确使用者仅管理获授权的服务器，可选 AI 为用户自行配置的文本分析。说明软件的真实范围，避免将预览当成已开售的产品。

## 本机演示

[英文首页](demo/index.html)以 MuseTerm 为品牌，介绍终端、SSH 和 AI 协作。Watch the demo 播放[示例工程录屏](../media/README.md)，使用隔离英文测试副本的真实界面。导航中的 [MuseTerm Ops](demo/ops.html)进入运维产品页。在产品页点击 MuseTerm 可返回主站。

在运维产品页选择 Run sample checks。在[交互演示](demo/demo.html)中选择 Northwind，依次查看 09:00 的磁盘用量 94%、10:00 的 95% 重复告警合并、11:00 的 68% 恢复。最后一轮 web-04 仍超时。切换 Fjord Labs 可检查另一客户的内存恢复。报告会保留所选客户和轮次。

- View report 打开[英文虚构报告](demo/report.html)，可打印或另存 PDF。Download report 生成 Markdown。导入[本地检查器](../../tools/ops/README.md)的 JSON 后仅可导出本地 Markdown，网页不会上传读数或调用 SSH。
- [定价](demo/pricing.html)沿用验证假设。Ops Pro 每月 15 美元或每年 149 美元，Agency 每月 49 美元或每年 499 美元。均未开售。现有 Mac 试用不绑定付款。
- [条款、隐私和退款说明](demo/policies.html)覆盖网站、Mac 产品与 Ops 订阅。首次付费购买 14 个自然日内可申请全额退款，续费单独审核。

### 打包与验证

在仓库根目录执行，使用 Ruby 和 Pandoc。目标目录必须尚不存在。打开打包后的 index.html，生成的 34 份资源包含帮助与政策页面。演示目录本身不含生成页面。

```sh
ruby tools/ops/build_site.rb /private/tmp/MuseTerm-Ops
OPS_SITE_DIR=/private/tmp/MuseTerm-Ops node tools/ops/site_test.cjs
node tools/ops/demo_test.cjs
ruby tools/ops/check_test.rb
ruby scripts/check_release_versions.rb
```

需要可解析 Playwright 的 Node 和本地 Chrome。设置 OPS_PREVIEW_DIR 为已有目录可保存界面和 A4 样例。脚本不会发布站点。

### 2026-12-29 移动端基准

使用 Lighthouse 13.9.1 对生产首页进行移动端模拟，首屏不接受统计，录屏保持未播放。优化前两次、优化后三次。受网络和本机负载影响，保留实测范围。

| 指标 | 原官网 | 本次上线 |
| --- | --- | --- |
| 性能得分 | 71–96 | 100 |
| SEO、可访问性、最佳实践 | 各 100 | 各 100 |
| 最大内容绘制 LCP | 2.7–2.9 秒 | 1.0–1.1 秒 |
| 首次加载传输量 | 366–491 KiB | 51 KiB |
| 累积布局偏移 CLS | 0 | 0 |

另抽测 Ops 产品页、Claude Code 指南、独立播放页，四项评分均为 100。实验室分数用于排查回归。搜索曝光和真实用户体验另看 Search Console 与实际访问数据。上线时 Google 已收录根网址，新页面仍需独立抓取和索引。

### 从下载到使用

1. 官网在 GA4 按来源或落地页查看 `museterm_download_click`。网站分析与 Mac 统计分开控制，不做跨端身份匹配。
2. 1.280.0 没有客户端统计。1.297.0 主动授权后共享使用统计。1.298.0 仅在主动同意后计数一次，暂停详细统计。没有核实可以默认计数的地区，系统地区不参与授权。统计新增只看自愿参与的首启，单列存量首次接入。仪表盘的活跃计数包含仅报告一次安装的设备，无法据此推断其后续使用或流失。
3. 在近 30 天首启中查看有效使用、试用、结账入口和生产授权激活。使用本地或 SSH 终端、传输成功、使用智能体或接管、运行剧本或巡检、导出报告都算核心使用。同一安装每天每项只计一次。生产授权激活排除测试商店和自动续验，核对实收及退款以支付平台为准。
4. D1、D7、D30 分别取观察日已经完整结束的最近 30 个首启日。分母为空显示横线，最后一周可能被离线补报修订。留存、功能和转化均有自愿参与偏差。客户端未启用时不生成安装标识，关闭将清空队列，删除成功后再次加入会重建标识并计入存量。

### Railway 发布

1.296.0 上线抽测共 189 个布局和 53 项线上响应。日文安装页与对比页移动 Lighthouse 的四项评分均为 100。计算器页面的 CSP 明确禁止连接，Lighthouse 从页面内读取 robots.txt 时报告 CSP violation，SEO 92，其余三项 100。请独立请求 [robots.txt](https://museterm.app/robots.txt) 并用 Search Console 实测，保留计算器的本地数据限制。

生产构建另需 cwebp 和 Ruby 的 rexml。打包后运行 `ruby tools/ops/seo_test.rb NEW_DIRECTORY/public`，可追加一个已经存在的站外报告目录生成 JSON 和 Markdown。检查所有规范页从首页可达、标题和摘要唯一、面包屑与结构化数据一致、视频资源存在。再设置 `OPS_SITE_DIR=NEW_DIRECTORY/public` 运行两个 Node 脚本 `tools/ops/site_test.cjs` 和 `tools/ops/analytics_test.cjs`。线上复核 /index.html、/help、/help.html/ 保留参数并返回 308，/help.html 返回 200，未知路径返回 404。

先用 `ruby tools/ops/prepare_railway.rb NEW_DIRECTORY` 创建全新目录。核对 public 中的文件和三份部署配置，在已关联 museterm 项目的目录中运行 `railway up NEW_DIRECTORY --path-as-root -s website -e production --detach`。不要从仓库根目录整体上传。用 `railway deployment list -s website` 核实成功，并检查 /healthz、主页面与各政策路径。Nginx 使用 Railway 的 PORT 环境变量，默认 8080。仅 website 服务使用本部署包。订阅回调服务须独立部署。
