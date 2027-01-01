# MuseTerm 插件体系

> 状态：P0 至 P4 的宿主已合入。SDK 当前为 `0.2.0-rc3`，包含 `screenProviders` / `agent.screen.read` 与 `autoRespondProviders` / `agent.auto_respond` 的清单校验；Agent 屏幕分类器已接入按需异步调用（内置规则优先、结果低置信度），常驻分类进程、设置页调试按钮、`museterm plugin screen`、插件偏好编辑和 CLI 更新提示均已提供。审批自动应答默认关闭，由宿主受控发送肯定编号，详见 [AGENT_AUTO_RESPOND.md](AGENT_AUTO_RESPOND.md)。三个示例插件还没有在应用界面里完整走一遍。
> 基线：应用 `1.280.0`（`AppVersion.value`，构建号 461）。
> 语言：插件以 TypeScript 编写、以编译后的 JavaScript 运行。
> 索引：<https://github.com/niuwoai/museterm-plugins-manifest>，与应用仓库分开。新插件向那个仓库提拉请求。本机检出仍是 `~/Sites/museterm-plugins-manifest/`，应用按这个本地目录安装。

## 结论

插件是用户装上的不可信代码，跑在应用进程外面。命令面板只读 `package.json` 里的清单，不为了列出一行而执行插件。用户选中、生成命令或录制结束之后，应用才短暂拉起一个被 Seatbelt 限制的 Node 进程，按清单里写明的导出函数调一次。

写伪终端、读钥匙串、弹确认框、Touch ID、120 秒接管租约，都留在 Swift 进程里。插件没有这些入口。它可以让应用把一行命令填进当前标签，不能让应用替它按回车。

公开 SDK 是新包 `@niuwoai/museterm-plugin`，只有类型、清单校验和 JSON Schema。现有的 `@niuwoai/museterm` 仍然只负责下载命令行并讲 MCP，不变成 SDK。

## 从 PI 和 Raycast 拿什么

PI 的扩展跑在编程代理进程里面，用 jiti 直接执行 TypeScript，`export default function (pi)` 之后可以 `registerTool`、`registerCommand`、`registerShortcut`，并用 `pi.on` 接生命周期。`tool_call` 可以拦住一次调用，`before_agent_start` 可以改系统提示词。扩展拥有当前用户的完整操作系统权限。参见 [extensions.md](https://github.com/badlogic/pi-mono/blob/main/packages/coding-agent/docs/extensions.md)。

Raycast 的扩展以 `package.json` 为准。命令、参数、偏好和 AI 工具都先写在清单里，宿主不执行扩展就能建索引。命令分 `view`、`no-view`、`menu-bar`；没有界面的命令是一个短命进程。AI 工具由宿主的模型去调，不是扩展自己订阅终端字节。参见 [Manifest](https://developers.raycast.com/information/manifest) 和 [Lifecycle](https://developers.raycast.com/information/lifecycle)。

| 点 | PI | Raycast | MuseTerm v1 |
| --- | --- | --- | --- |
| 进程 | 进程内 | 每次命令一个进程 | 每次调用一个进程，且必须先过 Seatbelt |
| 发现命令 | 执行代码后注册 | 读清单 | 读清单 |
| TypeScript | jiti 直接跑 `.ts` | 作者先编译 | 作者先编译，宿主只跑 `dist/index.js` |
| 界面 | 自己的 TUI | React | 没有。只往现有命令面板和 AI 浮层加行 |
| 能拦住宿主 | 能，且能改写输入 | 不能 | 不能。宿主的确认框不可被插件取消 |
| 信任 | 等同用户本人 | 商店审核加权限 | 本机显式启用，默认关闭，沙箱先于公开源一键安装 |

不拿过来的部分：jiti、进程内扩展、热重载后重新执行入口、插件改系统提示词、插件持有模型密钥、React 视图、菜单栏模式、打开仓库就执行里面的插件。

## 接到哪里

命令面板在 [CommandPalette.swift](../museterm/CommandPalette.swift)。`CommandPaletteItem.Action` 是封闭枚举：新建标签、命令搜索、任务端口、设置、标签、快捷路径、SSH、录制、已学习命令。搜索是同步的前缀、子串和子序列打分。已学习命令在执行前走 `TerminalCommandRiskAnalyzer`，不是只读就弹现有确认框。插件不往这个枚举里加具体动作，只加一个旁路：`plugin(pluginID, commandID)`。

AI 命令在 [AICommandAssistant.swift](../museterm/AICommandAssistant.swift)。双击 Control 或 Shift 唤起。生成使用固定的本地化系统提示词，上下文是标签、本地还是 SSH、用户、主机、目录、shell、环境。解析只收最多两条单行、不含换行的候选。填入走 `sendToolInput`，只写命令字节，不写回车；选中标签变了就不写。风险画像由应用重算，不信模型自己报的风险。Provider 仍是现有那组：OpenAI、Anthropic、Google、Azure、OpenRouter、SomeIM、Ollama、llama-server、Magpie、自定义。

录制在 [TerminalShortcuts.swift](../museterm/TerminalShortcuts.swift)。记的是 PTY 字节。回显关闭的内容不进普通录制 JSON，而是以稳定密钥引用保存在 MuseTerm 私有统一密钥库；密钥管理页可查看来源和完整录制引用。删除录制或步骤只解除引用，不删除值；被引用的值无法删除。界面仍最多展示 24 条，完整快照不会因此截断。回放可以要求 Touch ID，也可以关掉 MCP、CLI 和 AppleScript。工具桥的 `save_shortcut` 不能存密码，也不能覆盖已经带受保护输入的录制。

对外自动化已经在进程外：`@niuwoai/museterm` 下载 Ruby 命令行，走 MCP，应用侧用 `Application Support` 下权限 `0700` 的 JSON 文件桥。写入要先配对、再开开关，接管是 120 秒租约。插件不接这条桥，也拿不到配对令牌。

## 不能让插件绕过的事

这几条是对着现有代码核过的，不是假设。

受保护录制与「设置 › 自动化 › 密钥」现在共用 `MuseTerm/Secrets` 下的统一文件库。插件沙箱必须同时禁止读取录制数据和密钥数据，即使二者都位于原生应用专用目录。同一个用户进程若能读取加密库和本地密钥文件就可能解密，因此「协议里不传字节」不够，进程必须读不到整个私有目录。

钥匙串项没有访问控制列表。`MuseTermKeychain` 的服务名是 `com.museterm.credentials`，AI 密钥在 `im.some.museterm.ai-credentials`，工具桥令牌在 `im.some.museterm.tool-access`。查询只有 class、service、account，可访问性是 `kSecAttrAccessibleAfterFirstUnlock`。同用户进程可以自己调 `SecItemCopyMatching`。插件进程不能拿到钥匙串权限，密钥也不会注入给它。

风险分析把 `echo`、`printf`、`env`、`printenv`、`cat`、`head`、`tail` 算作只读。只读命令在命令面板里不弹确认框。插件若能让应用直接执行这类命令，就可以在没有确认的情况下把密钥文件打到终端上。v1 根本不提供「执行并回车」。填入也比已学习命令更严：只要命令不是空，填入前都走现有确认框，包括分析结果是只读的。未知风险按危险处理。

AI 填入今天不弹这个框，它靠的是不发回车、由人自己按。内置模型这条不改。插件产生的命令不能借这条路：即使用户按的是「填入」，也要先过确认框，再写不带回车的字节。插件不能要求宿主追加回车。

生产环境沿用现有复核，不因为命令来自插件就取消。

## 进程

```mermaid
flowchart LR
  subgraph app [Swift 进程]
    palette[命令面板]
    ai[AI 命令]
    rec[录制]
    gate[确认、风险分析、填入]
  end
  manifest[(插件 package.json)]
  subgraph node [Seatbelt 里的 Node]
    js[dist/index.js]
  end
  palette -->|只读清单| manifest
  palette -->|用户选中后| js
  ai -->|候选请求| js
  rec -->|保存后的元数据| js
  js -->|message 或 fill| gate
  gate -->|不带回车的字节| pty[当前标签]
```

通信是插件进程标准输入输出上的换行分隔 JSON-RPC 2.0。标准错误只进日志，不当协议。帧上带协议版本。宿主不认的方法直接拒绝。

没有长驻宿主，也不用登录项拉起 Node。命令面板打开、每次按键、空查询，都不生成进程。进程只在三种时候出现：用户执行一条插件命令、一次 AI 生成要问插件要候选、一次录制已经保存完成。超时就杀掉：命令 5 秒，AI 候选 2 秒，录制回调 1 秒。杀掉之后内置功能照常可用。

Node 不从 `PATH` 里找。`PATH` 上的 `node` 可以被换掉。运行时由应用自己管理，版本钉死，放在应用的支持目录里。P1 要求用户在设置里填 Node 22 或更高版本的绝对路径，键是 `plugin.node.path`，不从 `PATH` 搜。公开源一键安装要等应用自带运行时之后。

Seatbelt 配置在第一个插件进程之前就要有，不是后续阶段。v1 的配置拒绝：

- 读录制目录、工具桥目录、钥匙串
- 访问网络
- 写插件自己的目录以外的位置；临时文件只能写宿主给的那个临时目录
- 读用户主目录里除插件目录以外的内容

验收要有一条：插件进程读 `protected-vault.key` 失败，读工具桥目录失败，钥匙串查询失败，对外连接失败。这条没过，P1 不算完成。

## 清单

清单是 `package.json` 的 `museterm` 字段。入口文件不能注册清单里没有的命令。宿主不调清单里没有的导出。

```json
{
  "name": "@example/museterm-deploy",
  "version": "0.1.0",
  "type": "module",
  "museterm": {
    "schemaVersion": 1,
    "engines": { "museterm": ">=1.262.0" },
    "entry": "dist/index.js",
    "displayName": { "en": "Deploy", "zh-Hans": "部署" },
    "permissions": ["palette", "terminal.fill"],
    "commands": [
      {
        "id": "staging",
        "title": { "en": "Deploy staging", "zh-Hans": "部署到预发" },
        "subtitle": { "en": "Fill a deploy command", "zh-Hans": "填入部署命令" },
        "symbol": "shippingbox",
        "priority": 100,
        "export": "deployStaging"
      }
    ]
  }
}
```

`schemaVersion` 不是 1，或者 `engines.museterm` 不覆盖当前应用版本，宿主不加载。

`screenProviders` 是可选的屏幕分类器声明，必须与 `agent.screen.read` 权限同时出现。宿主只在内置规则无法判断、声明过的 Agent 位于前台且屏幕变化时，异步调用一次分类器；结果只作为低置信度观察，不能覆盖集成上报。设置页的“用当前屏幕测试”和 `museterm plugin screen --plugin <包名>` 可以直接查看同一个导出的诊断结果；两者都不写 Agent 快照。声明格式、运行时接入和安全边界见 [AGENT_SCREEN_PLUGINS.md](AGENT_SCREEN_PLUGINS.md)。

`autoRespondProviders` 是可选的审批自动应答提议器，必须与 `agent.auto_respond` 权限同时出现。插件只能返回 `approve` 或 `skip`；宿主在总开关开启且通过黑名单后，才对本地标签发送当前选中的肯定编号。详见 [AGENT_AUTO_RESPOND.md](AGENT_AUTO_RESPOND.md)。

声明 `keyRemaps` 需要 `agent.key_remap` 授权。宿主原生执行 Control 或 Option 字母组合键映射。唯一允许的 Command 来源是带 `when: "clipboard_image"` 的 `command+char:v`。不允许将 Command 组合键或回车用作目标。可通过布尔偏好控制映射。

`galleryUploadPreview` 只接受 JSON 布尔值。仅当 `when` 为 `clipboard_image` 且目标为 `control+char:v` 时才可设为 `true`。直接按 Ctrl+V 会原样透传。按键重复、组字、SSH 和仅附加会话不会创建预览。插件看不到剪贴板图片。

AGY 优化器 `0.5.0-rc1` 保留 `0.3.0` 的三项权限。宿主在本地读取提醒偏好并处理 AGY 审批通知和桌面宠物提醒。单独声明 `attentionHooks` 的插件仍须获得 `attention.hook` 授权。

用户能看见的字符串必须同时有 `en` 和 `zh-Hans`。缺当前语言时用 `en`，缺 `en` 则这一条贡献在安装时被拒绝。宿主按应用当前语言取值，不把插件文案写进应用自己的 `Localizable.strings`。

命令完整 id 是 `plugin:<包名>:<command.id>`。包名里的 `/` 换成 `__`，使它能做一个路径分量。与 `app:`、`learned:`、`shortcut:`、`path:`、`ssh:`、`tab:` 撞车的注册直接拒绝。同一个完整 id 安装两次，后一次失败并说明是哪一个包占着，不静默覆盖。

`priority` 限制在 0 到 380。新建标签是 900，置顶的已学习命令是 1000，插件不能排到它们前面。`symbol` 只能是 SF Symbol 名，非法名字回落到 `puzzlepiece.extension`。

每一行都带插件显示名和种类「插件」。插件不能把自己的行装成 SSH、录制或应用动作。

权限是闭集：

| 权限 | 允许 | 不允许 |
| --- | --- | --- |
| `palette` | 在命令面板出现，执行后返回一条消息 | 写终端 |
| `terminal.fill` | 返回一行要填入的命令 | 回车、按键、鼠标、接管租约 |
| `ai.suggest` | 在内置候选之外再给候选 | 改系统提示词、读密钥、替换 Provider |
| `recording.observe` | 录制保存之后收到元数据 | 字节、密码长度、钥匙串账户名、回放、改录制 |
| `agent.screen.read` | 声明 `screenProviders` 后，宿主在内置规则返回 unknown 时异步读取声明 kind 的存活屏幕尾部，并把插件结果作为低置信度观察 | 滚动历史、完整 PTY、按键、鼠标、写终端 |
| `agent.auto_respond` | 声明 `autoRespondProviders` 后，对宿主已识别的审批菜单返回 `approve`/`skip` 提议 | 指定按键内容、Always allow、SSH 自动应答、任意 PTY 写入 |
| `agent.key_remap` | 声明 `keyRemaps` 后，在本地标签的匹配前台 Agent 下由宿主原生重映射允许的控制/Option 字母组合键 | 拦截图片粘贴之外的 `Command` 快捷键、注入回车或任意文本、读取按键内容 |
| `attention.hook` | 按声明的 `attentionHooks` 处理匹配的通知和桌面宠物提醒 | 代替用户进行终端输入或作出审批决定 |

没有 `pty.read`，没有网络权限。`agent.screen.read` 只覆盖存活视口尾部（最多 16 个非空行、8192 字符），不含回滚历史；屏幕里可能有回显开着时输入的秘密，所以同意文案明确说明插件自己的代码和日志可能保留它。宿主在接入分类器之前不会读取或发送屏幕。完整设计见 [AGENT_SCREEN_PLUGINS.md](AGENT_SCREEN_PLUGINS.md)。`agent.auto_respond` 的按键始终由宿主发送，完整边界见 [AGENT_AUTO_RESPOND.md](AGENT_AUTO_RESPOND.md)。

安装或权限集合变大时，设置页用中文列出每一项权限实际能看到什么。用户确认之前插件保持关闭。权限变小不用再问。宿主把启用时看到的权限集合写进 `state.json`；重新加载时如果清单多出新权限，插件会自动回到关闭状态，并在设置页显示“权限已变化，需要重新确认”的提示，等用户再次确认。

## 三个贡献点

### 命令面板

静态行来自清单，参与现有打分，不启动 Node。用户执行后，宿主调清单里的导出函数：

```ts
export async function deployStaging(
  input: {
    commandID: string
    preferences: Record<string, string | number | boolean>
    tab: {
      id: string
      targetKind: "local" | "ssh"
      environment: string
    }
  }
): Promise<
  | { type: "message"; title: string; body?: string }
  | { type: "fill"; command: string }
>
```

`tab` 只有 id、本地还是 SSH、环境。目录、用户、主机和 shell 不进命令入参。那些字段只给拿了 `ai.suggest` 的生成函数，并且写在授权说明里。

`message` 由应用弹出来，不写终端。`fill` 必须有 `terminal.fill` 权限，否则当成错误。宿主用现有解析器的限制：一行、不含 CR/LF、去空白。然后跑风险分析，弹确认框，确认时选中标签必须仍是调用开始时的那个。通过之后只写命令字节。

按查询动态出行不在 v1。它会让每次按键等 Node。以后若做，也是异步追加、查询一变就丢弃、失败时静态行还在。

### AI 命令

拿了 `ai.suggest` 的插件可以导出：

```ts
export async function suggest(input: {
  request: string
  context: {
    targetKind: "local" | "ssh"
    targetName: string
    user: string | null
    host: string | null
    workingDirectory: string | null
    shell: string | null
    environment: string
  }
}): Promise<{ candidates: { command: string; explanation: string }[] }>
```

宿主不把系统提示词、API 密钥、Provider 配置或屏幕交给插件。上下文里的用户、主机、目录和 shell 会出现在授权说明中。插件自己写的日志宿主控制不了，所以这一权限的文案要写明会看到这些字段。

返回值逐条过现有解析限制：单行、无换行、解释最多 600 字。插件带来的风险标签丢掉，由宿主重算。内置两条候选保留。插件候选另起一区，每个插件最多两条，同时最多四个插件，每条标出来源。不和内置候选抢同一个两条名额。超时或进程失败则只显示内置候选。

填入仍是上面的 `fill` 规则，不走今天内置 AI 那条不确认就写入的路。

### 录制

只有保存完成之后的一个事件：

```ts
export async function onRecording(event: {
  type: "capture.finished"
  shortcut: {
    id: string
    title: string
    eventCount: number
    durationMilliseconds: number
    hasProtectedInput: boolean
    requiresUserAuthentication: boolean
    allowsAutomationPlayback: boolean
  }
}): Promise<void>
```

没有字节，没有文本，没有每步的长度，没有 `protectedBytesReference`。返回值忽略。插件不能开始、停止、保存、替换或回放，不能把 `allowsAutomationPlayback` 从关改成开，也不能取消 Touch ID。标题不接受插件的修改，避免把命令藏进会出现在面板里的标题。

## 偏好

v1 只有 `text`、`boolean`、`dropdown`。值由应用存，按插件隔离，卸载时一起删。不做密码型偏好：现有钥匙串没有访问控制列表，注入到插件进程里也等于把秘密交给不可信代码。密码型要等独立的钥匙串服务名、只有应用能读的访问控制，以及卸载时按 `plugin/<id>/<name>` 删除。

## SDK

`@niuwoai/museterm-plugin` 的 `0.1.0-rc1` 已放在 `npm/museterm-plugin`，尚未发布。`publishConfig.access` 为 `public`，发布标签是 `rc`。它导出：

- 上面这些入参、返回值和清单的 TypeScript 类型
- `definePlugin(manifest)`，只做类型检查，不连应用
- `checkPluginPackage(packageJson, { appVersion })`，校验完整的 `package.json`
- 与应用将来读到的同一份 JSON Schema，路径是 `schema/manifest.schema.json`，方言是 draft 2020-12，校验使用 ajv 的 `Ajv2020`

不含二进制，不下载命令行，不包装 MCP，不读工具桥目录。作者用自己的 `tsc` 产出 `dist/index.js`。宿主不跑 TypeScript，也不嵌 jiti。

P0 的校验已经能拒绝：缺字段、缺 `en` 或 `zh-Hans`、未知权限、不是 1 的 `schemaVersion`、空命令、优先级超过 380、重复的命令和偏好、下拉框默认值不在选项里、`preinstall` / `install` / `postinstall` / `prepare`，以及 `file:`、`link:` 和 git 依赖。版本范围支持精确版本、`*`、`>=最低版本`、`>=最低版本 <上限` 及用 `||` 连接的区间。正式版高于同号 rc。AGY 优化器使用 `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1`，排除已发布且无法解析预览字段的 `1.279.0`。

AGY 优化器在主仓保留内置副本，并与独立插件仓同步。索引仓库是 <https://github.com/niuwoai/museterm-plugins-manifest>：根目录 `index.json` 列出 `name`、`version`、`description` 和 `repository`，编译结果在 `plugins/<包名>/`。四个示例各自还有独立仓库；前三个 `engines.museterm` 是 `>=1.263.0-rc1`，屏幕识别示例要求 `>=1.274.0-rc6`：

| 包 | 权限 | 做什么 |
| --- | --- | --- |
| `@example/museterm-repo-daily` | `palette`、`terminal.fill` | 填入 `git status --short`、`git log -5 --oneline`、`git branch --show-current` |
| `@example/museterm-troubleshoot` | `palette`、`ai.suggest` | 按请求文本匹配本地排查短语，不读目录，不联网；命令面板只报短语数量 |
| `@example/museterm-recording-ledger` | `palette`、`recording.observe` | 录制保存后把白名单字段写进自己的临时目录，命令面板显示最近一条 |
| `@example/museterm-agy-screen` | `palette`、`agent.screen.read` | 识别 Antigravity 的 MCP 工具审批菜单，结果作为低置信度观察 |
| `@niuwoai/museterm-agy-optimizer`（随应用内置，源码在仓库 `examples/museterm-agy-optimizer`） | `palette`、`agent.auto_respond`、`agent.key_remap` | 默认关闭。为本地 agy 命令、工具及文件编辑与创建提供审批提议，支持 `Option+V` / `Command+V` 转 `Ctrl+V` 和贴图上传预览 |

`ai.suggest` 不能单独出现：清单有命令就必须有 `palette`。排查插件的命令只返回 `message`，候选仍然只来自 `ai.suggest`。

## 安装

目录是应用支持目录下新的 `Plugins/<id>/`，权限 `0700`，与工具桥目录、录制目录分开。一个包一个目录。

安装命令固定带 `--omit=dev --ignore-scripts`。宿主拒绝自身或依赖带有 `preinstall`、`install`、`postinstall`、`prepare` 的包，也拒绝 `git:` 和 `file:` 依赖。现有 CLI 包的 `postinstall` 会下载二进制，插件不能继承这个行为。

只有用户级。不读仓库里的 `.museterm/`。打开一个项目不得执行别人提交的代码。本地文件夹可以装，界面上标成未签名的本地代码。

没有商店，没有自动更新，没有目录监视。改了文件要用户在设置里重新加载。重新加载只重读清单；权限变大则再次确认。热重载会让未确认的修改直接生效，所以不做。

单个插件崩溃只禁用它自己，命令面板仍显示它的静态行，执行时显示错误。宿主日志只记插件 id、导出名、耗时和错误类别，不记命令文本、上下文和标准错误里的负载。

## 分期

每一期都能单独交付。前一期没有完成标准，不开后一期。

**P0，只有类型。已完成，尚未发布。** SDK 和 JSON Schema 在 `npm/museterm-plugin`，版本 `0.1.0-rc1`。完成标准：示例清单能被校验拒绝掉缺字段、缺中文、非法权限和错误的 `schemaVersion`。`npm test` 已覆盖这四项。

**P1，静态命令。宿主已写入，测试通过。** 设置里按索引里的包名或本地目录安装，默认关闭。命令面板显示静态行。执行可以返回 `message`。安装器拒绝生命周期脚本和 `file:`、`link:`、git 依赖。Seatbelt 验收已通过：插件自己的文件可读，家目录下的保险箱文件、工具桥目录和同级文件不可读，钥匙串查询失败，对外连接失败。

**P2，填入。宿主已写入。** `terminal.fill` 权限。每次非空填入都先确认，包括 `echo` 这类只读命令。确认时选中标签必须没变，写入不带回车。正式环境或危险命令会再确认一次。应用界面里用 `echo`、`cat` 和一条危险命令各走一遍还没做。

**P3，AI 候选。宿主已写入。** 插件候选独立成区并标来源。每个插件最多两条，同时最多四个插件。插件超时时内置两条仍然出现。插件候选的填入走 P2 的确认，不走内置 AI 的直接写入。

**P4，录制观察。宿主已写入。** 只在保存完成之后发元数据。请求只带白名单字段：`id`、`title`、`eventCount`、`durationMilliseconds`、`hasProtectedInput`、`requiresUserAuthentication`、`allowsAutomationPlayback`。测试确认载荷没有 `events` 和 `protectedBytesReference`。回放、Touch ID 和自动化开关的既有测试这次没有重跑。

以后才考虑：按查询动态出行、读屏幕、网络、密码偏好、带哈希确认的项目级插件、插件视图、商店。插件不注册 MCP 工具。外部代理仍走现有工具桥；以后若要让宿主模型调用插件命令，也是宿主去调，不把工具桥令牌交给插件。Agent 屏幕探测插件的最小扩展点、权限边界与失败降级见 [AGENT_SCREEN_PLUGINS.md](AGENT_SCREEN_PLUGINS.md)。

## 不做

- 不把 Node / Bun 放进 SwiftUI 进程。
- 不用插件钩子取代风险确认、Touch ID 或接管租约。
- 不让插件写回车、发按键、发鼠标、建隧道、打开 SSH、回放录制。
- 不让插件读取应用里的模型 API Key 或密钥库明文。
- 不做项目仓库级 `.museterm/` 自动加载。

## 侧栏标题栏

宿主统一在右上角提供分离或停靠、更多操作和关闭按钮，插件无需重复绘制。带后台进程的面板可在「···」菜单中查看日志、重启插件。重启会丢失进程中尚未持久化的状态。纯网页面板仅提供「重新加载页面」。原生聊天面板在菜单底部另有「清空对话」。

从 1.301.0 开始，点击「在独立窗口中打开」将当前插件面板移出右侧栏。每个面板只有一个实例，重复点击侧栏入口会激活已有窗口。在独立窗口内点击「放回右侧栏」可返回主窗口。关闭按钮直接关闭面板，不执行停靠。分离和停靠复用同一视图，保留当前会话、页面及草稿，不触发额外的关闭和打开事件。独立窗口分别报告可见性和焦点，无需新增清单权限。

## 侧栏选择器交互规范

用户选定一项后立即应用选择，收起弹窗并把焦点还给输入框，不增加「完成」步骤。需要多项时，保留已选项，允许重新打开选择器继续添加。选择器外应能查看和移除已选项。鼠标和键盘选择采用相同行为。

切换服务商是筛选模型的中间步骤，选定模型后收起整个菜单。选择操作保留已有草稿，不自动发送消息。涉及终端写入的安全确认仍需单独完成。

## 从侧栏查询模型

MuseTerm 1.300.0 起，已启用且获得 `ai.chat` 权限的插件可在 Worker 中调用 `await host.ai.listModels(provider)`，返回 `{ models: string[] }`。通过 `host.ai.listProviders()` 获取服务商 ID。老版本宿主可先判断 `host.ai.listModels` 是否存在。服务商不支持列出模型或查询失败时允许用户填写 ID。向 `host.ai.streamChat` 同时传入 `provider` 和 `model` 可指定本次请求的模型，不改变全局设置。

## 从侧栏管理标签

从 MuseTerm 1.299.0 和插件 SDK 0.4.0 开始，已启用的侧栏 Worker 可以通过以下接口操作当前窗口。参考 [termBot](../examples/museterm-termbot/README.md)。

| Worker 接口 | 所需权限 | 行为 |
| --- | --- | --- |
| `host.terminal.listTabs()` | `terminal.tabs` | 返回 `{ tabs }`，每项含完整 UUID、短编号、脱敏标题、类型、环境和选中状态 |
| `host.terminal.newTab()` | `terminal.tabs` | 使用默认配置创建本地标签并返回摘要 |
| `host.terminal.focusTab(tabID)` | `terminal.tabs` | 按完整 UUID 切换，返回标签摘要 |
| `host.terminal.getContext(tabID)` | `terminal.read_context`，指定 UUID 时另需 `terminal.tabs` | 读取脱敏上下文，不切换焦点 |
| `host.terminal.fill(command, tabID)` | `terminal.fill`，指定 UUID 时另需 `terminal.tabs` | 目标必须已选中。原生确认后填入，不附加回车。取消返回 `{ ok: false }` |

省略可选 UUID 时沿用当前标签。传入无效或已关闭的 UUID 时请求失败，不回退到当前标签。把用户选中的标签和建议命令绑定在 Worker 内，勿将终端输出或模型回复当作控制消息。WebView 本身没有通用终端 RPC 权限。

MuseTerm 1.307.0 的标签摘要还包含进程代次 `runID` 和输入修订 `inputRevision`。SDK 0.6.0 识别敏感权限 `terminal.inspect`，该权限供 termBot 使用。仅内置版本能自动发送白名单检查并回车。通用 `terminal.fill` 保持原行为。

termBot Worker 通过 `beginInspection` 提交命令、目标身份、输入修订和是否请求自动执行。宿主校验后返回一次性编号。调用 `waitInspection` 等待命令完成，或用 `cancelInspection` 放弃回传。宿主要求同时具备标签、读取、填入、检查和 AI 权限。每个面板会话和目标终端同时最多各跟踪一条命令。

## 从命令打开右侧面板

MuseTerm 1.281.0 起，已启用的插件可通过 `sidecar.panel` 权限控制自己在 `sidecarPanels` 中声明的面板。命令还需 `palette` 权限。即使尚未启动面板 Worker，命令也可以直接返回下列结果。

```js
return { type: "openSidecar", panelId: "inspector", width: 440 }
```

返回 `{ type: "closeSidecar", panelId: "inspector" }` 只会关闭该面板。主终端会随右侧面板的开关和拖动自动调整布局。

清单可选填 `minWidth`（280–900）、`defaultWidth`（280–960）和 `maxWidth`（280–1200），按从小到大排列。用户拖动后的宽度按面板保存，窗口较小时宿主还会为终端预留空间。

Worker 的 `host.sidecar` 和网页的 `window.museterm.sidecar` 提供相同的异步操作。

```js
await host.sidecar.open({ panelId: "inspector" })
await host.sidecar.setWidth({ minWidth: 320, defaultWidth: 440, maxWidth: 720, width: 480 })
const state = await host.sidecar.getState()
await host.sidecar.close()
```

省略 `panelId` 时默认操作当前会话的面板。Worker 控制器可实现 `onOpen`、`onClose`、`onVisibilityChange`、`onFocus` 和 `onBlur`，也可用 `onLifecycle(event)` 统一处理。网页用 `const unsubscribe = window.museterm.onLifecycle(callback)` 订阅，销毁时调用 `unsubscribe()`。事件含 `type`、`panelId`、`isOpen`、`isVisible` 和 `isFocused`。

## v2 扩展：Bun + TypeScript 引擎、插件中心与 Sidecar 面板

在 P0–P4 沙箱基线上新增了以下能力（全部保持 API Key 零暴露、Seatbelt 沙箱隔离与用户显式权限确认）：

- **Bun 原生 TypeScript 运行时**（`TerminalPluginRuntime.swift`）：自动探测本机 `bun`（支持 `plugin.bun.path` 自定义配置），可直接执行 `.ts` / `.tsx` 插件入口，无需手动 `tsc` 编译；同时向后兼容既有 Node.js 插件。依赖安装优先使用 `bun install --production --ignore-scripts --no-save`。
- **多源插件中心**（`PluginCenterView.swift`、`TerminalPluginRegistryClient.swift`、`TerminalPluginArchiveInstaller.swift`）：
  - **服务端 / GitHub 索引源**：默认指向 `https://raw.githubusercontent.com/niuwoai/museterm-plugins-manifest/main/index.json`，支持添加多个自定义 HTTPS（或本地开发 `http://localhost`）索引 URL，支持 `downloadUrl` + `sha256` 校验与 GitHub 仓库归档拉取。
  - **本地 ZIP 包安装**：支持文件选择或拖拽 `.zip` 安装，解压前严格阻断 Zip Slip 路径穿越、符号链接与超大包，自动兼容 GitHub 单层包装目录。
  - **本地开发目录**：保留原有目录安装与一键重载工作流。
- **Sidecar 侧边面板与双向 Host Capabilities Bridge**（`TerminalPluginSidecarSession.swift`、`TerminalPluginHostBridge.swift`、`PluginSidecarView.swift`）：
  - 新增权限：`sidecar.panel`、`ai.chat`、`terminal.read_context`、`playbook.draft`、`storage`。
  - 支持两种面板形态：
    - `kind: "chat"`：原生 SwiftUI 侧边聊天宿主（直接联动 40 款皮肤、MuseTerm 已配置 Provider/Model 选择器、流式输出、终端上下文开关和一键安全填入按钮）。
    - `kind: "webview"`：非持久化 `WKWebView` 沙箱，仅允许加载插件目录内声明的本地 HTML，通过 `window.museterm` 与后台 Bun 进程双向通信。
  - 宿主通过反向 JSON-RPC 2.0 代理 `host.ai.streamChat`（使用 `AIExplainClient`，绝不向插件暴露 API Key）、脱敏后的 `host.terminal.getContext`、经确认门禁的 `host.terminal.fill`、`host.playbook.submitDraft` 以及每插件独立隔离的 `PluginData/<id>/kv.json`。
- **参考插件**：[examples/museterm-sidecar-chat](../examples/museterm-sidecar-chat) 提供纯 TypeScript + Bun 编写的 Sidecar AI 聊天栏与 WebView 上下文检查器示例。

## v3 扩展：通用浮层容器、全桌面宠物舞台与零运行时纯 WebView 插件

为了让新手引导、桌面宠物等偏界面/陪伴型体验完全脱离核心代码，宿主额外提供两类极薄的通用界面容器与脱敏引导桥：

- **零运行时纯 WebView 插件模式**：只声明 `modalSurfaces` 或 `stageWidgets` 的插件可省略 `entry`，无需本机安装 Node 或 Bun 即可开箱即用；前端在非持久化沙箱 `WKWebView` 内通过 `window.museterm.invoke` 直接调用经权限校验的 `TerminalPluginHostBridge`，并实时同步 MuseTerm 40 套皮肤的 `--mt-*` CSS 变量。
- **居中浮层容器（`modalSurfaces` + `ui.modal`）**（`PluginModalOverlayView.swift`）：支持居中磨砂浮层、原生 `Esc` 与点击外部关闭；仅官方内置签名插件（`isBundled`）支持 `defaultEnabled: true` 与 `autoOpenOnFirstLaunch: true`，第三方插件始终保持安装后默认关闭与显式授权。
- **全桌面透明宠物容器（`stageWidgets` + `ui.stage`）**（`PluginDesktopPetManager.swift`、`PluginSurfaceWebView.swift`）：基于无边框、透明、`.nonactivatingPanel` 级 `NSPanel` 跨桌面悬浮；插件通过 `window.museterm.setHitRegions` 上报可交互矩形，宿主按实时光标位置与已上报矩形动态联动 `NSPanel.ignoresMouseEvents` 与 `WKWebView.hitTest`，使透明空白区域在窗口级完整穿透点击、拖选与滚轮事件且绝不抢夺终端键盘焦点；支持跨屏拖拽与边缘磁吸，并由宿主右键菜单提供不可绕过的「勿扰 1 小时 / 隐藏宠物 / 管理插件」门禁。
- **脱敏引导状态与语义事件总线（`app.guide`）**（`PluginUIEventBus.swift`、`TerminalPluginHostBridge.swift`）：只暴露布尔/计数级就绪状态与安全原生跳转（`host.ui.openSettings`、`host.ui.openAIAssistant`、`host.ui.openPluginCenter`、`host.ui.openCommandPalette`、`host.ui.focusTab`），绝不泄露密钥、命令原文或 PTY 字节。
- **随包内置官方伴侣插件**：
  - `@niuwoai/museterm-onboarding`（[examples/museterm-onboarding](../examples/museterm-onboarding)）：交互式首分钟新手引导台（配置 AI、现场试玩与真机唤起 AI 命令助手、探索插件生态，收起时平滑交接给桌面宠物）。
  - `@niuwoai/museterm-pet-gummy-bunny`（[examples/museterm-pet-gummy-bunny](../examples/museterm-pet-gummy-bunny)）：软糖小兔全桌面宠物，承接后台 Agent 审批提醒、长命令完工、连续报错协助、渐进式终端小课堂与空闲打盹。
