# MCP Streamable HTTP 使用示例（占位 token）

默认关闭；在「设置 › 工具 › MCP」打开后仅监听 `127.0.0.1`。下面的 `<TOKEN>` 占位符必须在创建 token 时一次性获取，不能从列表或日志找回。

```bash
curl -sS http://127.0.0.1:8765/mcp \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"example","version":"0"}}}'
```

响应头带 `MCP-Session-Id`。后续每个请求同时携带该头与 `MCP-Protocol-Version: 2025-11-25`：

```bash
curl -sS http://127.0.0.1:8765/mcp \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'MCP-Session-Id: <SESSION>' \
  -H 'MCP-Protocol-Version: 2025-11-25' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'

curl -sS http://127.0.0.1:8765/mcp \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'MCP-Session-Id: <SESSION>' \
  -H 'MCP-Protocol-Version: 2025-11-25' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'

curl -sS http://127.0.0.1:8765/mcp \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'MCP-Session-Id: <SESSION>' \
  -H 'MCP-Protocol-Version: 2025-11-25' \
  -H 'Content-Type: application/json' \
  -H 'Accept: text/event-stream' \
  -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_shortcuts","arguments":{}}}'
```

`Accept: text/event-stream` 返回一个标准 `event: message` 后结束，不提供持续事件流或恢复；`GET` 返回 405。结束会话：

```bash
curl -sS -X DELETE http://127.0.0.1:8765/mcp \
  -H 'Authorization: Bearer <TOKEN>' -H 'MCP-Session-Id: <SESSION>'
```

所有请求每次都重新校验 Bearer、策略版本与有效期限；撤销、过期或 ACL 变更后旧会话立即失效。禁止把真实 token 写入脚本、仓库、日志或聊天。
