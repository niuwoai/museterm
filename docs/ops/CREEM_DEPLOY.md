# MuseTerm Ops 订阅服务部署与沙盒验收

[授权接入说明](CREEM.md) · 2026-12-29 · v1.291.0-rc1 · Build 473

## 本次验收范围

使用 Creem 测试商店和官方测试卡，通过 Chrome 打开托管结账页。测试脚本只接受测试商店、对应订单、虚构邮箱和带测试标识的页面。Creem 的 [CLI 投递模式](https://docs.creem.io/api-reference/endpoint/list-pending-webhook-events)提供原始请求体和签名。脚本把它们转发给本机 Docker，再向 Creem 确认实际响应码。无公网入站连接。

| 测试商品 | 结账及后续动作 | 重建容器后的结果 |
| --- | --- | --- |
| Pro 月付 15 美元 | 支付后通过商户 API 激活、验证和释放设备，随后全额退款 | 权益已收回 |
| Pro 年付 149 美元 | 支付后预约期末取消 | 权益有效至当期截止时间 |
| Agency 月付 49 美元 | 支付后立即取消 | 权益已收回 |
| Agency 年付 499 美元 | 测试拒付后仍处于待支付状态，无订阅及许可证。原订单改用成功卡重试 | 权益有效至当期截止时间 |

四次 checkout.completed、四次 subscription.paid、一次 refund.created、一次 subscription.scheduled_cancel 和一次 subscription.canceled 均返回 200。错误签名返回 401。已核对实际订单金额、套餐、状态及有效权益截止时间。本轮 subscription.paid 来自首次付款，未等待下一周期扣款。退款后订阅可能仍为 active，要停止续费需单独取消。退款阻断持续到新的成功付款。

桌面 API 校验返回 404。商户 API 能验证同一许可证。[Creem 说明](https://docs.creem.io/features/addons/licenses)要求在每个商品的 Delivery → License Key 打开 Let apps check keys without an API key。打开后使用仍有效的 Agency 年付订单复测。未验收原生 Mac 在线激活、公网 HTTPS 回调和正式收款。

## 本机单实例部署

需要 Node 24、Docker Compose v2 和本机 Docker 引擎。浏览器测试还需要 Chrome 和可从 Node 解析的 Playwright。命令均从仓库根目录运行。不要在共享终端输出凭据。测试目录为仓库外或已忽略的私密目录，权限 0700。放入现有的 sandbox.json 与 OpsCatalog.json。前者含测试商店创建时获得的 apiKey、storeId 等私密字段。后者只含公开测试商品信息。

```sh
export OPS_SANDBOX_DIR=/absolute/private/test-store
node tools/ops/creem/sandbox.cjs init
node tools/ops/creem/deploy.cjs
curl --fail --include http://127.0.0.1:18787/healthz
```

init 注册或核对测试监听器，保存 listener.json 与 webhook.secret。不要同时初始化多个进程。部署脚本验证商店环境，通过标准输入将精简商品配置和签名密钥交给无网络的配置容器。服务使用非 root 账号、只读根目录和独立的 config、state 卷。商户 API 密钥和认领凭据不进入容器。仅主机回环地址可以通过发布端口访问服务。探针只检查进程响应，实际存储和订单状态另由验收脚本检查。

```sh
docker compose -p museterm-ops-test -f tools/ops/creem/compose.yaml ps
docker compose -p museterm-ops-test -f tools/ops/creem/compose.yaml stop billing
docker compose -p museterm-ops-test -f tools/ops/creem/compose.yaml start billing
```

重跑 deploy.cjs 会重建服务，保留卷。更新前备份两卷，按敏感数据保护。回滚时停止当前实例，在原项目名下从已验证的上一版本重新部署。若数据格式不兼容需恢复配套快照并重放停机期间事件。不要删除卷或让多个进程同时写入。

## 沙盒操作

以下命令创建新测试会话。每个会话会输出一个本地请求标识，订单路径位于私密目录。将 REQUEST 替换为对应标识。参数可选 pro 或 agency，以及 month 或 year。一次只处理一个状态变更。

```sh
node tools/ops/creem/sandbox.cjs checkout agency year
node tools/ops/creem/pay-test.cjs REQUEST decline
node tools/ops/creem/pay-test.cjs REQUEST success
node tools/ops/creem/sandbox.cjs sync
node tools/ops/creem/order-test.cjs active REQUEST
node tools/ops/creem/order-test.cjs merchant REQUEST
node tools/ops/creem/order-test.cjs desktop REQUEST
```

sync 是单次拉取。测试容器常驻，拉取程序按需运行。事件延迟时可重复 sync。不要为同一笔已付款订单重复结账。merchant 使用测试商户 API，desktop 使用免密钥客户端 API。两者都验证激活、绑定设备和解绑，只有后者要求商品开关。

对三笔独立的已付测试订单分别执行变更。测试脚本限制为当前测试商店下由本工具创建的订单，并要求当前权益有效。每个命令都会改变对应测试订阅或交易，执行后会自动同步回调。

```sh
node tools/ops/creem/order-test.cjs scheduled REQUEST_A
node tools/ops/creem/order-test.cjs immediate REQUEST_B
node tools/ops/creem/order-test.cjs refund REQUEST_C
ruby tools/ops/creem/verify.rb NEW_DIRECTORY active=REQUEST_A revoked=REQUEST_B revoked=REQUEST_C
node --test tools/ops/creem/server.test.cjs
```

verify.rb 仅读取订单和本地权益，另发送一条错误签名探针。输出不含订单标识及授权码的 Markdown、JSON 报告。新一轮测试应使用新目录。结束长期测试后在测试商店后台停用不再需要的 CLI 监听器，并清理不再使用的测试订阅。

## 公网环境准备

1. 选定独立服务器和域名。主站可用 museterm.app，运维产品使用 /ops.html，建议回调与权益服务使用 billing.museterm.app，测试使用 billing-test.museterm.app。域名仅为建议，未注册或改动 DNS。
2. 在独立目录准备 OpsCatalog.json 和 webhook.secret。公网投递使用 HTTPS 类型的 Creem Webhook 及其独立签名密钥。不要复用 CLI 监听器密钥。正式目录不可存放沙盒文件。商品清单应使用对应商店的真实商品和权益 URL。
3. 通过 OPS_CONFIG_DIR 指定该目录，OPS_MODE 指定 test 或 prod，OPS_PORT 指定空闲回环端口，运行部署脚本。不同模式使用不同 Compose 项目及卷。容器不负责证书终止。
4. 反向代理只转发 POST /v1/webhooks/creem 和 POST /v1/entitlements，保留原始请求体和 creem-signature，关闭请求体日志，限制请求大小与频率。不要公开状态卷和健康检查。监控投递失败、磁盘、可用性及备份恢复。
5. 上线前用测试域名重新验收原生应用激活、续费、退款与过期。测试与正式商店、域名、密钥、数据完全分离。正式收款另行启用。
