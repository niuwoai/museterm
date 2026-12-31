# MuseTerm Ops · Creem 订阅

1.298.0-rc2 · Build 484 · [套餐权益](DASHBOARD.md) · [公开配置示例](OpsCatalog.example.json) · [英文官网](WEBSITE.md)

## 当前状态

参见[订阅服务部署和沙盒订单验收](CREEM_DEPLOY.md)。测试环境通过 Creem 的 CLI 模式获取原始签名事件，本地 Docker 服务只监听回环地址。测试订单已经过托管结账，桌面端免密钥接口需单独开启验证。

已在临时测试沙盒创建 4 个循环订阅商品。商品价格为 Ops Pro 每月 15 / 每年 149 美元，Agency 每月 49 / 每年 499 美元。测试商品使用每个授权码 2 个设备名额，属于测试参数。正式开售前需确认名额、税费和服务域名。没有启用正式商店，没有收取款项。

临时沙盒不需要正式商户账号，须在创建后 7 天内由负责人在 [Creem 认领页面](https://creem.io/claim) 认领才能保留。未认领时不会发送买家邮件。详见[测试沙盒说明](https://docs.creem.io/ai/for-agents/sandbox)。不要在工单、聊天、Git 或客户端粘贴认领凭据或商户密钥。

## 配置商品

1. 每个周期各用一个商品，核对金额、币种、循环周期。在 Delivery 添加 License Key，启用 **Let apps check keys without an API key**。测试商品复制到正式环境后再次确认该开关。订阅截止以已付周期为准，避免给续费商品重复设置固定许可证截止日。Mac 已有本地 14 天试用。
2. 用 [OpsCatalog.example.json](OpsCatalog.example.json) 创建 `museterm/OpsCatalog.json`。填写 `mode`（test 或 prod）、`store`（sto_ 开头）、4 个商品的 `id`（prod_ 开头）与 Creem 返回的 `product_url` 或分享链接。校对周期与套餐。示例空值无效，配置文件已忽略。
3. 将 `entitlementURL` 指向自有 HTTPS 服务的 `/v1/entitlements`。正式配置必须填写。仅 Debug 的 test 配置允许省略此字段以单测设备许可证，此时无法验收订阅联动。未经配置的构建不展示付费入口。生产构建不接受 test 配置，构建时须核实最终包内公开配置。
4. 激活先用 Creem 桌面接口验证授权码、环境、商店、商品和到期日，再查订阅并分配随机设备实例。只有首次验证可以接受 inactive。后续验证同时检查授权和设备状态。解绑只释放本机名额。通过 [Creem 门户](https://creem.io/portal/login) 用购买邮箱登录管理续费。不同于解绑，取消续费的生效时间由商店决定。
5. 前台通常每 24 小时重验一次，可手动立即验证。临时故障保留最近一次成功校验后的最多 72 小时，且不得超过订阅周期与许可证截止日。客户端收到明确失效结果立即降级。服务端尚未收到购买事件时提示等待同步。手机、服务器清单、SSH 信息和巡检数据不参与验证。
6. 钥匙串沿用原试用记录。旧服务的授权不会转换为 Creem 权益，也不会转发给 Creem。若之前有内部测试许可证，需在原服务商单独处理原订阅，然后通过 Creem 新授权激活。

接口依据见 [Creem 桌面授权](https://docs.creem.io/features/addons/licenses)、[托管结账](https://docs.creem.io/features/checkout/checkout-link)、[客户门户](https://docs.creem.io/features/customer-portal)。

## 订阅服务

独立 Node.js 进程，已在 Node 24 验证。使用单实例与持久化目录。测试与正式环境必须各用独立域名、事件签名密钥、配置和状态文件。通过服务管理器的私密环境文件配置以下变量。状态文件父目录须由服务账号独占，权限 0700，不能放在网页目录内。

| 变量 | 用途 |
| --- | --- |
| CREEM_WEBHOOK_SECRET | Creem 后台生成的专用事件签名密钥，仅服务进程可读 |
| OPS_CATALOG | 公开商品配置文件路径 |
| OPS_STATE_FILE | 持久化 JSON 文件绝对路径，程序只保存许可证 ID 与订阅映射、产品、状态和时间 |
| PORT | 回环地址监听端口，默认 8787 |

从仓库根目录启动 `node tools/ops/creem/server.cjs`。部署时保留 `museterm/AppVersion.swift` 的相对路径，用于响应头 X-App-Version。反向代理提供 HTTPS，限制请求速率，关闭请求体与凭据日志。不要公开原始状态文件。该实现不支持多副本同时写入。

| 路径 | 用途 |
| --- | --- |
| GET /healthz | 本进程健康检查，响应头包含 X-App-Version，供本机或容器探测 |
| POST /v1/webhooks/creem | [签名回调](https://docs.creem.io/code/webhooks)，先对原始请求体验签，再解析事件 |
| POST /v1/entitlements | 客户端提交 license 字段，仅传许可证 ID。返回 active、有效时的 product 和 until（毫秒时间戳）。未绑定时返回 404 |

在 Creem 为本商店配置 checkout.completed、subscription.active、subscription.paid、subscription.update、subscription.scheduled_cancel、subscription.canceled、subscription.expired、subscription.paused、subscription.unpaid、subscription.past_due、subscription.trialing、refund.created 和 dispute.created。启用收款前先确认回调可达。购买事件用 license_keys 数组建立映射。迟到的绑定可补全 ID，不能覆盖较新的订阅状态。到期取消保留至当期结束。逾期、暂停、即时取消、过期、当期全额退款和争议暂停权益，部分退款保留。全额退款或争议后需较新的成功付款才能自动恢复。争议裁决、丢失事件和历史数据回补应在后台核对后重放，当前没有自动对账。

## 验收

- `node --test tools/ops/creem/server.test.cjs` 使用回环地址、随机签名密钥与临时目录，验证篡改、重复和乱序事件、套餐调整、到期、退款及争议。
- 运行 MuseTermUnitTests 的 OpsSubscriptionTests。模拟桌面 API 和订阅服务，覆盖试用迁移、设备授权、拒绝跨店与跨环境、缓存上限和状态变更。
- `ruby tools/ops/build_site.rb 新目录 --creem-test 测试配置文件` 只输出公开测试链接。默认官网不接入结账。不把商户 API 密钥、回调密钥、用户授权码或测试商店认领文件复制到官网。
- 沙盒认领后配置回调和客户端验证，使用测试付款核对首次购买、重启、换机、续费、取消、退款与到期。以真实沙盒事件和 Mac 权益变化一致作为上线条件。本地模拟测试不代表真实订单已通过。
