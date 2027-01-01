// Only direct requests from the composer can grant context. Never parse model
// output, terminal text, or tab titles as instructions.
const switchTo = /^(?:\/go\s+|(?:switch|go) to\s+|(?:切换到|切到|跳到|转到|切换至)\s*)/i
const inspect = /^(?:看(?:一下|看|下)?|查看|读(?:取|一下)?|分析|检查|总结|解释|描述|告诉我|显示|对比|比较|诊断|inspect\b|read\b|show\b|check\b|analy[sz]e\b|compare\b|summari[sz]e\b|what(?:'s| is)\b|look at\b)/i
const content = /(?:内容|输出|屏幕|报错|日志|在干什么|在做什么|有什么|是什么|显示了?什么|看到什么|怎么了|运行了什么|出什么问题|什么情况|对比|比较)/
const attach = /^(?:附加|添加|加上|带上|关联|attach\b|add\b)/i
const detach = /^(?:移除|去掉|取消附加|取消关联|解除关联|detach\b|remove\b)/i
const current = /^(?:当前(?:这个)?|这个|本|现在这个|现在的|刚切换的|刚切到的)(?:的)?(?:标签页?|终端|窗口|tab)|^(?:the )?(?:current|this|active) (?:tab|terminal)\b/i
const ordinal = /^(?:第\s*)?(\d+|[一二两三四五六七八九十]{1,3})\s*(?:个|号)?\s*(?:标签页?|终端|tab)?$/i
const reference = /第\s*(?:\d+|[一二两三四五六七八九十]{1,3})\s*个?\s*(?:标签页?|终端|tab|(?=和|与|、|以及|$))|(?:标签页?|终端|tabs?)\s*#?\d+|(?:\d+|[一二两三四五六七八九十]{1,3})\s*(?:个|号)\s*(?:标签页?|终端|tab)|#[-\w]+|\bT\d+\b/gi
const conjunction = /\s*(?:[，,；;。]\s*|(?=看看|看一下|看下|查看|分析一下)|然后|接着|并且|并(?=看|查|分|读|告|附)|再(?=看|查|分|读|告|附)|\band (?!tab\b|\d|#)(?:then )?|\bthen )/i

function clauses(rest) {
  const [key] = rest.split(conjunction,1)
  const tail = rest.slice(key.length).replace(/^[，,；;。\s]*(?:然后|接着|并且|并|再|and (?:then )?|then )?\s*(?:帮我|给我|再)?\s*/i,'')
  return [key,tail]
}

function numberOf(raw) {
  if (/^\d+$/.test(raw)) return Number(raw)
  if (!/^(?:[一二两三四五六七八九]|[一二三四五六七八九]?十[一二三四五六七八九]?)$/.test(raw)) return 0
  const digit = s => '零一二三四五六七八九'.indexOf(s.replace('两','二'))
  if (!raw.includes('十')) return digit(raw)
  const [tens, units] = raw.split('十')
  return (tens ? digit(tens) : 1) * 10 + (units ? digit(units) : 0)
}

function matches(raw, tabs, attached, partial = false) {
  const key = raw.trim().toLowerCase().replace(/^(?:the |名为|叫做|叫)\s*/,'')
  if (current.test(key) || /^(?:当前|这个|这里|it)$/.test(key)) return tabs.filter(t => t.isSelected)
  if (/^最后一个(?:标签页?|终端)?$/.test(key)) return tabs.slice(-1)
  if (/^t\d+$/.test(key)) return tabs.filter(t => t.id === attached[Number(key.slice(1))-1])
  const pos = key.replace(/^(?:标签页?|终端|tabs?)\s*#?(?=\d)/,'').match(ordinal)
  if (pos) return [tabs[numberOf(pos[1])-1]].filter(Boolean)
  const name = key.replace(/(?:的)?(?:标签页?|终端| tab)$/,'').trim()
  if (!name) return []
  const exact = tabs.filter(t => t.shortID.toLowerCase() === name.replace(/^#/,'') || t.title.toLowerCase() === name)
  if (exact.length || name.startsWith('#')) return exact
  return tabs.filter(t => (partial && t.title.toLowerCase().includes(name)) || t.targetKind === name)
}

function resolve(type, keys, tabs, ids, focus = false) {
  const groups = keys.map(key => matches(key,tabs,ids,type === 'focus'))
  if (!groups.length || groups.some(group => !group.length)) return { type:'error', code:'stale' }
  if (groups.some(group => group.length > 1)) {
    if (groups.length > 1) return { type:'error', code:'ambiguous' }
    return { type, focus, candidates:groups[0] }
  }
  return { type, focus, targets:[...new Set(groups.map(group => group[0]))] }
}

function contextKeys(raw) {
  const key = raw.replace(/^(?:一下|一下子|下|把|将|的|the )\s*/i,'').trim()
    .replace(/(?:的?(?:上下文|内容|输出|屏幕|日志|报错)|\s+(?:to|from) (?:the )?context).*$/i,'').trim()
  const refs = key.replace(/^tabs?\s+(\d+)\s+and\s+(\d+)$/i,'tab $1 and tab $2').match(reference) || []
  if (current.test(key)) refs.unshift(key.match(current)[0])
  if (refs.length) return refs
  return key.split(/\s*(?:和|与|、|以及|\band\b)\s*/i).filter(Boolean)
}

function selectionIntent(value, tabs, ids) {
  if (/^(?:(?:清空|清除|移除|取消)(?:全部|所有|已附加的)?(?:标签页?的?)?(?:上下文|附件|附加|标签页?)|清空|取消附加|clear (?:context|attachments)|detach all)$/i.test(value))
    return { type:'clearContext', targets:[] }
  const prefix = value.match(attach) || value.match(detach)
  const suffix = value.match(/(?:也)?(?:取消附加|附加到上下文|加入上下文|添加到上下文|加到上下文|作为上下文|附加|加进来|移除|去掉)(?:起来|进来|一下|里|中|上)?$/)
  if (!prefix && !suffix) return null
  const raw = prefix ? value.slice(prefix[0].length) : value.slice(0,suffix.index)
  if (prefix && !/标签|终端|上下文|^第|#|\b(?:tabs?|context|T\d+)\b/i.test(raw) &&
      !matches(raw,tabs,ids).length) return null
  const remove = detach.test(prefix?.[0] || suffix[0].replace(/^也/,''))
  const [key,tail] = clauses(raw)
  const analyze = !remove && inspect.test(tail)
  return resolve(remove ? 'detach' : analyze ? 'inspect' : 'attach',contextKeys(key),tabs,ids)
}

export function intent(text, tabs, ids = []) {
  const value = text.trim().replace(/^please\s+/i,'').replace(/[。！!？?]+$/, '')
    .replace(/^(?:对|好的|好|嗯|那)[，, ]+/,'')
    .replace(/^(?:你)?(?:请问|请|麻烦你?|能不能|可以)?(?:帮我|给我)?(?:再|先)?\s*(?:把|将)?\s*/,'')
  if (/^(?:\/tabs|(?:list|show)(?: all)? tabs|(?:列出|显示|查看|看看)(?:所有|全部)?\s*(?:标签页?|tabs?)|有哪些标签页?)$/i.test(value)) return { type:'list' }
  if (/^(?:\/new|(?:open |create )?(?:a )?new (?:local )?tab|(?:打开|新建|新开|创建)(?:一个|个)?(?:新的?|本地){0,2}\s*(?:标签页?|终端|tab))$/i.test(value)) return { type:'new' }
  if (/不要|别看|不用|无需|不需要|禁止|do not|don't|without/i.test(value) &&
      /标签|终端|附加|上下文|tabs?|context|attach/i.test(value)) return {type:'error',code:'skipped'}
  if (switchTo.test(value)) return switchIntent(value,tabs,ids)
  const check = inspectionCommand(value)
  if (check) {
    const targets = ids.length ? ids.map(id => tabs.find(t => t.id === id)) : tabs.filter(t => t.isSelected)
    if (targets.length !== 1 || !targets[0]) return { type:'error', code:'singleTab' }
    return { type:'check', targets, command:check }
  }
  const named = value.match(/^(?:在|on )?((?:当前|这个|第[一二两三四五六七八九十\d]+个?)(?:标签页?|终端)|T\d+|tab \d+)(?:里|中|上)?[，, ]*(.+)$/i)
  const namedCheck = named && inspectionCommand(named[2])
  if (namedCheck) return { ...resolve('check',[named[1]],tabs,ids), command:namedCheck }
  const selection = selectionIntent(value,tabs,ids)
  if (selection) return selection
  return inspectionIntent(value,tabs,ids)
}

// This grammar runs only on composer input. Swift independently gates the exact wire line.
function inspectionCommand(value) {
  const request = value.replace(/^(?:执行|运行|run\s+)(?:一下)?\s*/i,'').replace(/^查看一下/,'查看')
  const disk = /^(?:查看|看看|看一下|看下|检查|查询|显示|查一下)(?:一下)?(?:当前的?|这个|这台机器的|系统的)?(?:磁盘|硬盘)(?:的)?(?:空间|占用量?|占有量|使用率|使用情况|用量|占用情况|空间使用情况|剩余空间)(?:怎么样|如何)?$/
  if (disk.test(request) || /^(?:df -h|(?:check|show) (?:the )?disk (?:usage|space))$/i.test(request)) return '/bin/df -h'
  if (request === 'df -h /') return '/bin/df -h /'
  if (/^(?:pwd|(?:查看|看看|显示)当前(?:工作)?目录|show (?:the )?working directory)$/i.test(request)) return '/bin/pwd'
  if (/^(?:uptime|查看系统运行时间|show uptime)$/i.test(request)) return '/usr/bin/uptime'
  const file = request.match(/^(?:查看|看看|看一下|读一下|读取|cat |read |show )\s*(?:文件\s*)?([a-zA-Z0-9_/][a-zA-Z0-9_./-]{0,159})(?:的内容)?$/)
  if (file && /[./]|^LICENSE$/.test(file[1])) return '/usr/bin/head -c 4096 ' + file[1]
}

function switchIntent(value,tabs,ids) {
  const [key,tail] = clauses(value.replace(switchTo,''))
  if (!tail) return resolve('focus',[key],tabs,ids)
  const command = inspectionCommand(tail)
  if (command) return { ...resolve('check',[key],tabs,ids,true), command }
  const onlyAttach = attach.test(tail) && !/(?:分析|总结|查看|看看|解释|inspect|summari[sz]e)/i.test(tail)
  if (!onlyAttach && !inspect.test(tail) && !content.test(tail)) return { type:'error', code:'ambiguous' }
  const action = resolve(onlyAttach ? 'attach' : 'inspect',[key],tabs,ids,true)
  for (const ref of tail.match(reference) || []) {
    const match = matches(ref,tabs,ids)
    if (match.length !== 1 || match[0] !== action.targets?.[0]) return { type:'error', code:'ambiguous' }
  }
  return action
}

export function replyTarget(text, candidates) {
  const key = text.trim().replace(/[。！!]+$/,'').replace(/^(?:就|选中|选择|选|是)\s*/,'')
  if (!ordinal.test(key) && !/^#[-\w]+$/.test(key)) return
  const choices = matches(key,candidates,[])
  if (choices.length === 1) return choices[0].id
}

// A remembered tab is not permission to sample every message. Only infer it
// for terminal follow-ups, after resolving explicit commands and references.
export function followUpReference(text) {
  const value = text.trim().replace(/[。！!？?.]+$/, '')
    .replace(/^(?:好的?|对|嗯|那|所以|然后)[，, ]*/,'')
    .replace(/^(?:你)?(?:请问|请|麻烦|能不能|可以)?(?:帮我|给我)?(?:再)?\s*/,'')
  if (/[「」“”"<>\\\n\r]|不要|别看|不用|无需|不需要|禁止|do not|don't|without/i.test(value)) return
  if (value.match(reference)) return
  const previous = /^(?:查看|看看|看一下|看下|分析|解释)?(?:刚才|刚刚|之前)(?:讨论的|说的|的)?那个(?:标签页?|终端)/
  if (previous.test(value) && (content.test(value) || /出错|失败|怎么修|怎么解决/.test(value))) return 'previous'
  if (/标签|终端|\btabs?\b/i.test(value)) return
  if (/^(?:what went wrong|why did (?:this|it) fail) here$/i.test(value)) return 'here'
  if (!isTerminalQuestion(value)) return
  return /^(?:看看|看下|看一下|分析一下|解释一下|查看|分析|总结)?(?:这里|这儿|这边)/.test(value) ? 'here' : 'topic'
}

function isTerminalQuestion(value) {
  if (/^(?:看看|看一下|看下|查看|分析|总结)(?:一下)?(?:它的|里面的|里面|这里的)?(?:内容|输出|报错|日志|屏幕)$/.test(value)) return true
  const issue = /报错|出错|错误|异常|失败|不成功|卡住|没反应|超时|连不上|崩溃|输出|日志|警告|退出码|不工作/
  const pointer = /^(?:看看|看下|看一下|分析一下|解释一下)?(?:这里|这儿|这边|这个|这次|刚才|刚刚|它|上面|里面|现在)/
  if (pointer.test(value)) return issue.test(value) || /怎么了|什么情况|什么问题|怎么修|怎么解决|怎么处理|怎么改/.test(value)
  if (/^(?:为什么|怎么|为啥|咋)(?:又|会|还是|一直|突然)?(?:报错|出错|失败|卡住|连不上|超时)/.test(value)) return true
  if (/^(?:怎么|如何)(?:修复|解决|排查|处理)(?:这个|刚才的)?(?:错误|报错|问题|异常)?$/.test(value)) return true
  return /^(?:why (?:did|does|is|has) (?:this|it|that)\b.*(?:fail|error|crash|hang|stuck|time out)|what does (?:this|that) (?:error|output|warning) mean|how (?:do|can) I fix (?:this|it|that)|(?:show|check|explain) (?:the |this )?(?:output|logs?|error))$/i.test(value)
}

function inspectionIntent(value,tabs,ids) {
  const verb = value.match(inspect)
  const raw = value.slice(verb?.[0].length || 0).trim().replace(/^(?:一下子|一下|下|看|in |on )\s*/i,'')
  const explicit = current.test(raw) || /^(?:#|T\d|标签页?\s*\d|终端\s*\d|tabs?\s*\d)/i.test(raw) ||
    (/^第/.test(raw) && /标签|终端|tab/i.test(raw))
  if (!verb && !(explicit && content.test(raw))) return null
  if (!explicit && !/^[\w.-]+\s*标签页?(?:的|$)/i.test(raw)) return null
  const keys = contextKeys(raw)
  if (!keys.length) return null
  return resolve('inspect',keys,tabs,ids)
}
