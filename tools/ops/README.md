# MuseTerm Ops 本机巡检原型

在浏览器打开[英文离线演示](../../docs/ops/demo/ops.html)，选 **Run sample checks**，观察 4 台虚构主机。在人工复核中请受访者分别指出超出阈值的主机、没有完成检查的主机，再用 **Download report** 导出 Markdown。网页不连接 SSH、模型或外部网络。

## 在获准的本机生成快照

需要 Ruby 3.1 或更高版本。仅在当前机器执行以下命令，指定一个尚不存在的文件。

```sh
ruby tools/ops/check.rb --local snapshot.json
```

在[交互演示](../../docs/ops/demo/demo.html)使用 **Open local snapshot** 打开文件。网页只呈现固定字段，不接受自定义命令或原始日志。保存的 JSON 仅包含格式版本、UTC 采集时间、百分比和采集状态。导出前检查是否适合交付。真实快照不要提交到 Git。

- 每项最多等待 5 秒。首项通过 `df -Pk /` 读取根分区使用率。第二项只在 Linux 上读取 `/proc/meminfo`，取整后的使用率为 `100 × (MemTotal − MemAvailable) ÷ MemTotal`。macOS 内存显示不可用。90% 是演示复核线，并非统一告警标准。
- 进程退出码 0 表示完成采集，是否需要复核另行判断。2 表示不完整，仍生成快照。1 表示参数或文件错误。非零子进程退出、超时、缺退出码和不可解析的读数都不会变成成功。后续步骤跳过。Ctrl+C 中止当前进程，不生成完成报告。
- Ruby 原型和网页独立于应用。MuseTerm 内已另行实现[多主机健康检查和逐步执行](../../docs/ops/NATIVE.md)。原型输出与应用报告分开验证。

## 验证

使用带 Minitest 的 Ruby 和可解析 Playwright 的 Node 环境，浏览器测试需要 Chrome。测试使用隔离的临时浏览器配置。

```sh
ruby tools/ops/check_test.rb
node tools/ops/demo_test.cjs
node tools/ops/site_test.cjs
ruby scripts/check_release_versions.rb
```

浏览器测试覆盖样例、阈值边界、缺失数据、错误快照、报告内容、无网络请求、跨页操作和定价切换。官网六页各检查七种宽度。通过环境变量 `OPS_PREVIEW_DIR` 可另存界面截图和 PDF。详见[官网打包说明](../../docs/ops/WEBSITE.md)。

## 原生执行的试用验收条件

1. 先在获准的测试机验证普通 Linux 主机、SSH 重连和跳板场景。命令绑定会话 ID、进程代次、步骤 ID 与可靠命令边界。禁止用等待固定时间或仅匹配提示符确认成功。
2. 只有归属可信且退出码为 0 才能继续。超时、取消、身份变化、输入归属变化、断连、退出码缺失全部停止，不自动重发，保留逐主机原因。单机异常不能掩盖其他机器的状态。
3. 把采集完成与检查通过分开。至少验证正常、磁盘超线、权限不足、缺少命令、断连和重连错位，逐个核对报告及真实输出。未通过前禁止在生产环境自动执行。
