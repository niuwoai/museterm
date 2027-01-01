// Use only the parser. Never interpret model text as HTML or load external resources.
const answerParser = window.markdownit?.({ html:false, linkify:false })
  .disable(['link','image','autolink','reference'])

function openMarkdownElement(parent, token) {
  if (token.tag === 'table') {
    const wrapper = el('div','tableScroll')
    wrapper.tabIndex = 0
    parent.append(wrapper)
    parent = wrapper
  }
  const node = el(token.tag)
  if (token.tag === 'ol') node.start = Number(token.attrGet('start') ?? 1)
  if (token.tag === 'th' || token.tag === 'td') {
    if (token.tag === 'th') node.scope = 'col'
    const alignment = token.attrGet('style')
    if (alignment === 'text-align:right') node.className = 'alignRight'
    if (alignment === 'text-align:center') node.className = 'alignCenter'
  }
  parent.append(node)
  return node
}

function markdownCode(token, cards) {
  // Match the exact opening line even when display-only fences contain the same command.
  const card = token.type === 'fence' && token.level === 0 && cards.get(token.map[0])
  if (card && card.command === token.content.trim()) return cardView(card)
  return el('pre','',token.content.replace(/\n$/, ''))
}

function appendMarkdown(parent, tokens, cards) {
  for (const token of tokens) {
    if (token.hidden) continue
    if (token.nesting === 1) {
      parent = openMarkdownElement(parent, token)
    } else if (token.nesting === -1) {
      parent = token.tag === 'table' ? parent.parentElement.parentElement : parent.parentElement
    } else if (token.type === 'inline') {
      appendMarkdown(parent, token.children, cards)
    } else if (token.type === 'fence' || token.type === 'code_block') {
      parent.append(markdownCode(token, cards))
    } else if (token.type === 'code_inline') {
      parent.append(el('code','',token.content))
    } else if (token.type === 'softbreak' || token.type === 'hardbreak' || token.type === 'hr') {
      parent.append(el(token.type === 'hr' ? 'hr' : 'br'))
    } else {
      parent.append(token.content)
    }
  }
}

function renderMarkdown(node, text, cards = []) {
  const content = el('div','markdown')
  const byLine = new Map(cards.map(card => [card.sourceLine, card]))
  try {
    appendMarkdown(content, answerParser.parse(text, {}), byLine)
  } catch (error) {
    console.warn('termBot Markdown rendering failed', error.name)
    node.textContent = text
    return
  }
  // Keep wide tables at the column the reader chose as new chunks arrive.
  const offsets = Array.from(node.querySelectorAll('.tableScroll'), table => table.scrollLeft)
  node.replaceChildren(content)
  content.querySelectorAll('.tableScroll').forEach((table, i) => {
    if (offsets[i]) table.scrollLeft = offsets[i]
  })
}
