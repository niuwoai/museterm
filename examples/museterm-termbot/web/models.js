function createModelPicker({ $, t, zh, post, label, el, icon, picker, input }) {
  const copy = zh ? {
    title:'选择模型', provider:'服务商', search:'搜索或输入模型 ID', reload:'刷新列表',
    follow:'跟随 MuseTerm 设置', loading:'正在获取模型…', use:'使用 ',
    unavailable:'未能获取列表。可以重试或直接输入模型 ID。', manual:'当前版本支持手动输入模型 ID。',
    setup:'请先在 MuseTerm 的 AI 设置中配置服务商。', empty:'没有发现模型，请输入模型 ID。'
  } : {
    title:'Choose model', provider:'Provider', search:'Search or enter a model ID', reload:'Refresh models',
    follow:'Use MuseTerm settings', loading:'Loading models…', use:'Use ',
    unavailable:'Could not load models. Retry or enter an ID.', manual:'Enter a model ID on this version.',
    setup:'Configure a provider in MuseTerm AI settings.', empty:'No models found. Enter a model ID.'
  }
  const panel = $('#models')
  const button = $('#model')
  const selector = $('#provider')
  const search = $('#modelSearch')
  const list = $('#modelList')
  const status = $('#modelStatus')
  let providers = []
  let current = {}
  let choice
  let request = 0
  let discovered = []

  function active() {
    const provider = providers.find(p => p.id === current.provider)
    return choice || { provider:current.provider, model:provider?.configured ? current.model || provider.defaultModel || t.model : t.settings }
  }

  function updateLabel() {
    const { provider, model } = active()
    $('#model b').textContent = model
    const name = providers.find(p => p.id === provider)?.name
    label(button, [copy.title,name,model].filter(Boolean).join(' · '))
    $('#follow').textContent = (choice ? '' : '✓ ') + copy.follow
  }

  function close() {
    panel.hidden = true
    button.setAttribute('aria-expanded','false')
    request++
  }

  function choose(value) {
    choice = value
    updateLabel()
    close()
    input.focus()
  }

  function option(model, custom = false) {
    const provider = selector.value
    const picked = active()
    const row = el('button','modelRow')
    const selected = picked.provider === provider && picked.model === model
    row.setAttribute('aria-pressed',selected)
    if (selected) row.append(icon('check',15))
    row.append(el('span','',(custom ? copy.use : '') + model))
    label(row,model)
    row.onclick = () => choose({ provider, model })
    return row
  }

  function render() {
    const provider = selector.value
    const entry = providers.find(p => p.id === provider)
    const names = new Set([choice?.provider === provider && choice.model,
      current.provider === provider && current.model, ...discovered, entry?.defaultModel].filter(Boolean))
    const query = search.value.trim()
    const items = [...names].filter(m => m.toLowerCase().includes(query.toLowerCase()))
    const rows = items.map(name => option(name))
    if (query && !names.has(query) && !/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(query)) rows.push(option(query,true))
    if (names.has(query)) rows.sort((a,b) => Number(b.title === query) - Number(a.title === query))
    list.replaceChildren(...rows)
    list.scrollTop = 0
    if (!status.textContent && !names.size && !query) status.textContent = copy.empty
  }

  function load() {
    const provider = selector.value
    const available = providers.some(p => p.id === provider && p.configured)
    search.disabled = $('#reloadModels').disabled = !available
    selector.disabled = !selector.options.length
    discovered = []
    status.textContent = available ? copy.loading : copy.setup
    request++
    if (!available) return list.replaceChildren()
    render()
    post('models',{ provider,request })
  }

  function open() {
    picker.hidden = true
    panel.hidden = false
    button.setAttribute('aria-expanded','true')
    const available = providers.filter(p => p.configured)
    selector.replaceChildren(...available.map(p => new Option(p.name || p.id,p.id)))
    const preferred = active().provider
    if (available.some(p => p.id === preferred)) selector.value = preferred
    search.value = ''
    load()
    if (!search.disabled) search.focus()
  }

  function receive(message) {
    if (message.type === 'model') {
      const changed = JSON.stringify([providers,current]) !== JSON.stringify([message.providers,message.current])
      providers = message.providers
      current = message.current
      updateLabel()
      if (changed && !panel.hidden) open()
    } else if (message.request === request && message.provider === selector.value && !panel.hidden) {
      discovered = message.models
      status.textContent = copy[message.status] || ''
      render()
    }
  }

  $('#modelsTitle').textContent = copy.title
  label(selector,copy.provider)
  label(search,copy.search)
  search.placeholder = copy.search
  label($('#closeModels'),t.close)
  $('#closeModels').append(icon('close'))
  $('#closeModels').onclick = () => { close(); button.focus() }
  $('#reloadModels').textContent = copy.reload
  $('#reloadModels').onclick = load
  $('#follow').onclick = () => choose(undefined)
  selector.onchange = () => { search.value = ''; load(); search.focus() }
  search.oninput = render
  search.onkeydown = event => {
    if (event.isComposing) return
    if (event.key === 'ArrowDown') list.firstElementChild?.focus()
    if (event.key === 'Enter' && search.value.trim()) {
      list.firstElementChild?.click()
    }
  }
  list.onkeydown = event => {
    if (event.key === 'ArrowDown') event.target.nextElementSibling?.focus()
    if (event.key === 'ArrowUp') (event.target.previousElementSibling || search).focus()
  }
  button.onclick = () => panel.hidden ? open() : close()
  document.addEventListener('keydown', event => {
    if (!panel.hidden && event.key === 'Escape') { close(); button.focus() }
  })
  document.addEventListener('pointerdown', event => {
    if (!panel.contains(event.target) && !button.contains(event.target) && !panel.hidden) close()
  })
  updateLabel()
  return { close, receive, get choice() { return choice } }
}
