const host = window.museterm
const zh = host.locale.toLowerCase().startsWith('zh')
const t = zh ? {
  intro: '在这里聊天，随时切换或对比终端。', list: '列出所有标签页', create: '新建本地标签页',
  compare: '对比多个标签页', question: '对比所选标签页，找出关键差异和可能的错误。', attach: '选择标签',
  reset: '新对话', prompt: '问 termBot，或输入「切到第二个标签，看看输出」', send: '发送', stop: '停止显示',
  model: 'MuseTerm AI', settings: '请配置 AI', pick: '选择上下文 · 最多 4 个', remove: '全部移除',
  note: '指定只读检查可自动执行，脱敏输出发给模型分析', sharing: '检查可自动执行，终端脱敏片段会发给所选模型',
  manual: '这项检查需要你确认并按回车执行。', singleTab: '请只选一个要检查的标签。',
  untracked: '当前 Shell 不支持跟踪或命令可能涉及敏感信息。仅支持确认填入，不回传输出。',
  untrackedFilled: '已填入，请自行按回车。本次不会回传输出。',
  unavailable: '无法确认终端空闲。请检查 Shell 集成和输入行后重新提问。', running: '正在执行只读检查…',
  waitingReturn: '请在目标终端按回车。命令结束后会自动分析脱敏输出。', analyzing: '正在分析输出…',
  result: '查看脱敏输出', exitCode: '退出码', truncated: '已截断', noOutput: '命令没有输出。',
  changed: '命令或终端状态已变化，已停止采集。', timeout: '等待超过 3 分钟，已停止采集。终端命令可能仍在运行。',
  stopWatch: '停止等待，不中断终端命令', stoppedWatch: '已停止等待，未中断终端命令。',
  context: '已附加', cleared: '已清空标签上下文', switched: '已切换并附加', clarify: '请选择你指的标签，选定后继续',
  ambiguous: '请用标签序号或短编号分别指定目标。', limit: '一次最多附加 4 个标签，请先移除一些。',
  skipped: '没有读取终端。需要移除所有附加标签时，输入「清空上下文」。',
  empty: '没有打开的标签页', local: '本地', moved: '已切换到 ', created: '已新建 ', waiting: '正在思考…',
  aiError: '暂时无法回答。请检查 MuseTerm 的 AI 设置和网络，标签操作仍可使用。',
  stale: '无法确认目标标签，请刷新选择后重试。', review: '确认并填入…', filled: '已填入。请在目标终端检查后按回车。', declined: '已取消填入。',
  choose: '选择要切换的标签页', stopped: '已停止显示回复。', missing: '标签已关闭', another: '再选一个', close: '关闭'
} : {
  intro: 'Chat, switch tabs, or compare terminals.', list: 'List all tabs', create: 'New local tab',
  compare: 'Compare tabs', question: 'Compare the attached tabs. Identify key differences and likely errors.', attach: 'Add tabs',
  reset: 'New chat', prompt: 'Ask termBot or try “switch to tab 2 and show its output”', send: 'Send', stop: 'Stop displaying',
  model: 'MuseTerm AI', settings: 'Set up AI', pick: 'Attach up to 4 tabs', remove: 'Remove all',
  note: 'Supported checks run automatically and share redacted output with the model.', sharing: 'Checks may run automatically. Redacted excerpts go to the selected model.',
  manual: 'Review this check and press Return to run it.', singleTab: 'Select just one tab to inspect.',
  untracked: 'Shell tracking is unavailable or the command may be sensitive. Review and fill only.',
  untrackedFilled: 'Filled. Press Return yourself. Output will not be shared.',
  unavailable: 'Could not verify an idle prompt. Check shell integration and the input line, then ask again.', running: 'Running read-only check…',
  waitingReturn: 'Press Return in the target tab. Redacted output will be analyzed automatically.', analyzing: 'Analyzing output…',
  result: 'Redacted output', exitCode: 'Exit code', truncated: 'Truncated', noOutput: 'No command output.',
  changed: 'Command or terminal changed. Capture stopped.', timeout: 'Stopped waiting after 3 minutes. The command may still be running.',
  stopWatch: 'Stop waiting without interrupting the command', stoppedWatch: 'Stopped waiting. The terminal command was not interrupted.',
  context: 'Attached', cleared: 'Tab context cleared', switched: 'Switched and attached', clarify: 'Choose the tab you meant to continue',
  ambiguous: 'Specify each tab by position or short ID.', limit: 'Up to 4 tabs. Remove a tab before adding more.',
  skipped: 'No terminal was read. Type “clear context” to remove all attachments.',
  empty: 'No open tabs', local: 'Local', moved: 'Switched to ', created: 'Opened ', waiting: 'Thinking…',
  aiError: 'Check your MuseTerm AI settings and network. Local tab actions are still available.',
  stale: 'Target unavailable. Check your tab selection and try again.', review: 'Review & fill…', filled: 'Filled. Review and press Return in the terminal.', declined: 'Fill cancelled.',
  choose: 'Select a tab to switch to', stopped: 'Stopped displaying the reply.', missing: 'Closed tab', another: 'Add another', close: 'Close'
}
const $ = selector => document.querySelector(selector)
const input = $('textarea')
const send = $('#send')
const picker = $('#picker')
const attach = $('#attach')
const selected = new Map()
let tabs = []
let reply
const streamIntervalMs = 80
let streamText = ''
let streamTimer
let reviewing = false
let comparing = false
let questionBubble
const paths = {
  provider:'M3 7l9-4 9 4-9 4zM3 12l9 4 9-4M3 17l9 4 9-4', chevron:'M6 9l6 6 6-6',
  refresh:'M20 10a8 8 0 1 0-2 8M20 4v6h-6', search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0zM15 15l6 6',
  terminal:'M4 5h16v14H4z M8 9l3 3-3 3m5 0h3', reset:'M11 5H5v14h14v-6M10 14l1-4 8-8 3 3-8 8z',
  arrow:'M6 12h12m-5-5 5 5-5 5', list:'M3 6h2m4 0h12M3 12h2m4 0h12M3 18h2m4 0h12',
  create:'M4 4h16v16H4zM8 12h8m-4-4v8', compare:'M3 5h7v14H3zM14 5h7v14h-7z',
  attach:'M12 5v14M5 12h14', close:'M6 6l12 12M6 18L18 6', up:'M12 20V4m-7 7 7-7 7 7',
  stop:'M6 6h12v12H6z', check:'M4 12l5 5L20 6', bot:'M4 6h16v13H4zM12 3v3M9 11v3m6-3v3M2 11v3m20-3v3'
}
function icon(name, size = 17) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
  const path = document.createElementNS(svg.namespaceURI, 'path')
  path.setAttribute('d', paths[name])
  for (const [key, value] of Object.entries({ width:size, height:size, viewBox:'0 0 24 24', fill:name === 'stop' ? 'currentColor' : 'none',
    stroke:'currentColor', 'stroke-width':1.8, 'stroke-linecap':'round', 'stroke-linejoin':'round', 'aria-hidden':true })) svg.setAttribute(key, value)
  svg.append(path)
  return svg
}
function el(tag, cls, text) {
  const node = document.createElement(tag)
  if (cls) node.className = cls
  if (text) node.textContent = text
  return node
}
function label(button, text) {
  button.title = text
  button.setAttribute('aria-label', text)
}
const post = (type, fields = {}) => host.postMessage({ type, ...fields })
const models = createModelPicker({ $, t, zh, post, label, el, icon, closeTabs, finishSelection })
const nameOf = tab => '#' + tab.shortID + ' · ' + tab.title
const scroll = () => { $('main').scrollTop = $('main').scrollHeight }
function controls() {
  send.disabled = reviewing || (!reply && !input.value.trim())
  send.replaceChildren(icon(reply ? 'stop' : 'up', 19))
  label(send, reply?.dataset.watching ? t.stopWatch : reply ? t.stop : t.send)
  attach.disabled = !!reply || reviewing
  $('#model').disabled = !!reply || reviewing
  $('#reset').disabled = reviewing
  $('#current').disabled = !!reply || reviewing
  document.querySelectorAll('#thread button').forEach(btn => { btn.disabled = !!reply || reviewing })
  document.querySelectorAll('#chips button').forEach(btn => { btn.disabled = !!reply || reviewing })
}
function row(tab, picking, token) {
  const node = el('button','tab')
  const kind = tab.targetKind === 'ssh' ? 'SSH' : t.local
  const checked = selected.has(tab.id)
  node.append(icon(picking && checked ? 'check' : 'terminal'), el('b','', nameOf(tab)), el('small','',kind + ' · ' + tab.environment))
  label(node,nameOf(tab))
  if (picking) {
    node.setAttribute('aria-pressed', checked)
    node.disabled = !checked && selected.size >= 4
    node.onclick = () => {
      if (checked) selected.delete(tab.id)
      else selected.set(tab.id, tab)
      commitTabs()
    }
  } else node.onclick = () => {
    start()
    post(token ? 'resolve' : 'focus', { id: tab.id, token })
  }
  return node
}
function selection() {
  $('#options').replaceChildren(...tabs.map(tab => row(tab,true)))
  if (!tabs.length) $('#options').textContent = t.empty
  $('#detach').hidden = !selected.size
  updateAttachLabel()
  $('#chips').replaceChildren()
  let index = 0
  for (const [id, tab] of selected) {
    const chip = el('button','chip')
    const title = tabs.some(t => t.id === id) ? tab.title : t.missing
    chip.append(el('b','','T' + (++index) + ' · ' + title),icon('close',13))
    label(chip, nameOf(tab))
    chip.disabled = !!reply || reviewing
    chip.onclick = () => { selected.delete(id); commitTabs() }
    $('#chips').append(chip)
  }
  $('#note').textContent = selected.size ? t.sharing : t.note
}
function updateAttachLabel() {
  attach.replaceChildren(icon('attach',15), comparing && selected.size === 1 ? t.another : t.attach)
}
function closeTabs() {
  picker.hidden = true
  attach.setAttribute('aria-expanded','false')
  if (!selected.size) comparing = false
}
function finishSelection() {
  closeTabs()
  models.close()
  input.focus()
}
function commitTabs() {
  post('selectionChanged',{ hasSelection:selected.size > 0 })
  if (comparing && selected.size >= 2 && !input.value) input.value = t.question
  if (comparing && selected.size < 2 && input.value === t.question) input.value = ''
  finishSelection()
  selection()
  controls()
}
function openPicker(compare = false) {
  models.close()
  if (compare) {
    comparing = !input.value || input.value === t.question
    if (selected.size >= 2) return commitTabs()
  }
  picker.hidden = false
  attach.setAttribute('aria-expanded','true')
  selection()
  post('refresh')
}
function start() {
  models.close()
  comparing = false
  closeTabs()
  updateAttachLabel()
  $('#home').hidden = true
  const container = el('article')
  const title = el('div','botLabel')
  title.append(icon('bot'), 'termBot')
  reply = el('div','text',t.waiting)
  container.append(title,reply)
  $('#thread').append(container)
  controls()
  scroll()
}
function ask(text, ids = [...selected.keys()]) {
  if (!text || reviewing || reply) return
  const bubble = el('div','user')
  questionBubble = bubble
  if (ids.length) bubble.append(el('small','',ids.map((id,i) => 'T' + (i+1) + ' #' + selected.get(id).shortID).join('  ')))
  bubble.append(text)
  $('#thread').append(bubble)
  start()
  post('send', { text, ids, choice: models.choice })
}
function applyContext(message) {
  selected.clear()
  for (const tab of message.tabs) selected.set(tab.id,tab)
  selection()
  const names = message.tabs.map(tab => {
    const number = tabs.findIndex(live => live.id === tab.id) + 1
    const position = zh ? '第 ' + number + ' 个标签' : 'Tab ' + number
    return (number ? position + ' ' : '') + '#' + tab.shortID
  }).join('  ')
  questionBubble?.querySelector('small')?.remove()
  const summary = names ? (message.moved ? t.switched : t.context) + ' · ' + names : t.cleared
  if (message.analyzing) questionBubble?.prepend(el('small','',summary))
  else finish(summary)
  scroll()
}
function finish(text, cards) {
  if (!reply) start()
  clearStream()
  const node = reply
  if (cards) renderMarkdown(node, text, cards)
  else node.textContent = text
  reply = undefined
  controls()
  scroll()
  return node
}
function submit() {
  if (reply) {
    post('stop')
    finish(reply.dataset.watching ? t.stoppedWatch : t.stopped)
    return
  }
  const text = input.value.trim()
  if (!text || reviewing) return
  input.value = ''
  input.style.height = ''
  ask(text)
}
function cardView(card) {
  const section = el('section','proposal')
  const button = el('button','',t.review)
  section.append(el('b','',nameOf(card.target) + ' · ' + card.target.environment),el('pre','',card.command),button)
  button.dataset.token = String(card.token)
  button.onclick = () => {
    reviewing = true
    controls()
    post('review', { token:card.token })
  }
  return section
}
function clearStream() {
  clearTimeout(streamTimer)
  streamTimer = undefined
  streamText = ''
}
function streamAnswer(delta) {
  if (!reply) return
  streamText += delta
  if (streamTimer !== undefined) return
  streamTimer = setTimeout(() => {
    streamTimer = undefined
    renderMarkdown(reply, streamText)
    scroll()
  }, streamIntervalMs)
}
function watchCommand({ target, command, automatic }) {
  if (!reply) start()
  const section = el('section','inspection')
  section.append(el('b','',nameOf(target) + ' · ' + target.environment), el('pre','',command))
  reply.before(section)
  reply.dataset.watching = 'true'
  reply.textContent = automatic ? t.running : t.waitingReturn
  controls()
  scroll()
}
function showReceipt({ exitCode, output, truncated }) {
  if (!reply?.dataset.watching) return
  const details = el('details')
  const title = [t.result, t.exitCode + ' ' + exitCode]
  if (truncated) title.push(t.truncated)
  details.append(el('summary',exitCode === 0 ? '' : 'failed',title.join(' · ')), el('pre','',output || t.noOutput))
  reply.previousElementSibling.append(details)
  delete reply.dataset.watching
  reply.textContent = t.analyzing
  controls()
  scroll()
}
host.onMessage(message => {
  switch (message.type) {
    case 'tabs':
      tabs = message.tabs
      $('#current b').textContent = tabs.find(t => t.isSelected)?.title || t.empty
      selection()
      break
    case 'model': case 'models': models.receive(message); break
    case 'delta': streamAnswer(message.delta); break
    case 'list': {
      const action = message.purpose && message.purpose !== 'focus' ? t.clarify : t.choose
      const node = finish(message.tabs.length ? action : t.empty)
      node.append(...message.tabs.map(tab => row(tab,false,message.token)))
      node.scrollIntoView({ block:'start' })
      break
    }
    case 'context': applyContext(message); break
    case 'moved': finish((message.created ? t.created : t.moved) + nameOf(message.tab)); break
    case 'answer': finish(message.text, message.cards ?? []); break
    case 'proposal':
      finish(t[message.code]).append(cardView(message.card))
      scroll()
      break
    case 'inspection': watchCommand(message); break
    case 'receipt': showReceipt(message.receipt); break
    case 'error': finish(t[message.code]); break
    case 'reviewed':
      reviewing = false
      $('[data-token="' + message.token + '"]')?.replaceWith(el('div','',t[message.code]))
      controls()
      post('refresh')
      break
  }
})
function refresh() {
  document.documentElement.classList.toggle('light',host.theme === 'light')
  post('refresh')
}
document.documentElement.lang = zh ? 'zh-Hans' : 'en'
$('#intro').textContent = t.intro
$('#current span').append(icon('terminal'))
$('#current').onclick = () => ask(t.list, [])
label($('#current'), t.list)
$('#reset').append(icon('reset'))
label($('#reset'),t.reset)
$('#reset').onclick = () => {
  models.close()
  post('clear')
  clearStream()
  reply = undefined
  questionBubble = undefined
  selected.clear()
  closeTabs()
  $('#thread').replaceChildren()
  $('#home').hidden = false
  input.value = ''
  input.style.height = ''
  selection()
  controls()
  input.focus()
}
for (const key of ['list','create','compare']) {
  const button = el('button')
  button.append(icon(key,19),t[key],icon('arrow',16))
  button.onclick = () => key === 'compare' ? openPicker(true) : ask(t[key], [])
  $('nav').append(button)
}
$('#pickerTitle').textContent = t.pick
$('#dismiss').append(icon('close'))
label($('#dismiss'),t.close)
$('#dismiss').onclick = () => { closeTabs(); attach.focus() }
$('#detach').textContent = t.remove
$('#detach').onclick = () => { selected.clear(); commitTabs() }
attach.onclick = () => picker.hidden ? openPicker() : closeTabs()
input.placeholder = t.prompt
label(input, t.prompt)
input.oninput = () => {
  if (comparing) {
    comparing = false
    updateAttachLabel()
  }
  input.style.height = 'auto'
  input.style.height = Math.max(52,input.scrollHeight) + 'px'
  controls()
}
input.onkeydown = event => {
  if (event.key === 'Enter' && !event.isComposing && !event.shiftKey) {
    event.preventDefault()
    if (!reply) submit()
  }
}
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && !picker.hidden) { closeTabs(); attach.focus() }
})
document.addEventListener('pointerdown', event => {
  if (!picker.hidden && !picker.contains(event.target) && !attach.contains(event.target)) closeTabs()
})
send.onclick = submit
host.onFocus(refresh)
host.onOpen(refresh)
post('clear')
controls()
selection()
refresh()
