// Run with Playwright and Chrome. The worker uses synthetic terminal and model fixtures.
const { chromium } = require('playwright')
const { pathToFileURL } = require('node:url')
const path = require('node:path')
const fs = require('node:fs')
const assert = require('node:assert/strict')

async function checkMarkdown(page, host, chat, capture) {
  const table = [
    'Docker 所在文件系统已用 **97%**，只剩 **3.8G** 可用，建议优先排查。',
    '',
    '| 文件系统 | 总容量 | 已用 | 可用 | 使用率 |',
    '|---|---:|---:|---:|---:|',
    '| Docker 容器挂载所用的文件系统 | 99G | 91G | 3.8G | **97%** |',
    '| containerd 容器挂载所用的文件系统 | 200G | 166G | 35G | **83%** |',
    '',
    '同一组 `overlay` 行重复显示底层文件系统的用量，只计一次。'
  ].join('\n')
  const answer = page.locator('article .text').last()
  await page.locator('#reset').click()
  host.ai.streamChat = async (_, chunk) => {
    chunk(table.slice(0,50))
    chunk(table.slice(50))
    await answer.locator('tbody tr:nth-child(2)').waitFor()
    assert.equal(await answer.locator('button').count(),0)
    return { text:table }
  }
  await chat('总结一下磁盘占用情况。')
  assert.deepEqual(await answer.locator('th').allTextContents(),['文件系统','总容量','已用','可用','使用率'])
  assert.deepEqual(await answer.locator('td strong').allTextContents(),['97%','83%'])
  assert.equal(await answer.locator('td:last-child').first().evaluate(n => getComputedStyle(n).textAlign),'right')
  assert.equal(await answer.locator('code').textContent(),'overlay')
  assert.ok(await answer.locator('.tableScroll').evaluate(n => n.scrollWidth <= n.clientWidth))
  assert.ok(await page.locator('main').evaluate(n => n.scrollWidth <= n.clientWidth))
  await capture('markdown')

  const fence = '\x60\x60\x60'
  const mixed = [
    '## 检查', '- *使用率*', '', '> 仅供参考', '',
    '列名 | 值', ':---: | ---:', '`a\\|b` | **1**', '',
    '<img src=x onerror=alert(1)> ![x](https://example.org/a) [x](javascript:alert(1))', '',
    '~~~text', '| A | B |', '|---|---|', '~~~',
    fence + 'text', 'pwd', fence, fence + 'bash T1','pwd',fence
  ].join('\n')
  host.ai.streamChat = async () => ({ text:mixed })
  await chat('检查命令')
  assert.equal(await answer.locator('h2').textContent(),'检查')
  assert.equal(await answer.locator('li em').textContent(),'使用率')
  assert.equal(await answer.locator('blockquote').innerText(),'仅供参考')
  assert.equal(await answer.locator('table').count(),1)
  assert.equal(await answer.locator('td code').textContent(),'a|b')
  assert.equal(await answer.locator('img,a,script').count(),0)
  assert.match(await answer.innerText(),/<img src=x/)
  assert.deepEqual(await answer.locator('.markdown > pre').allTextContents(),['| A | B |\n|---|---|','pwd'])
  assert.equal(await answer.locator('.proposal pre').textContent(),'pwd')
  assert.equal(await answer.locator('button').count(),1)

  host.ai.streamChat = async (_, chunk) => {
    const text = 'Host | Path\n---|---\napi | /' + 'x'.repeat(100)
    chunk(text)
    const wide = answer.locator('.tableScroll')
    await wide.waitFor()
    await wide.evaluate(n => { n.scrollLeft = n.scrollWidth })
    return { text:text + '\n\nDone' }
  }
  await chat('显示路径')
  assert.ok(await answer.locator('.tableScroll').evaluate(n => n.scrollLeft > 0))
  assert.ok(await page.locator('main').evaluate(n => n.scrollWidth <= n.clientWidth))
}

async function checkInspection(page, host, chat, capture) {
  await page.locator('#reset').click()
  const starts = []
  host.terminal.beginInspection = async options => {
    starts.push(options)
    return {status:'watching', id:'test'}
  }
  let complete
  host.terminal.waitInspection = () => new Promise(resolve => { complete = resolve })
  host.ai.streamChat = async () => ({text:'根分区使用率为 **76%**，还有 **24G** 可用。\n\n\`\`\`bash T1\ndu -sh .\n\`\`\`'})
  const check = chat('查看磁盘占用')
  await page.locator('[data-watching]').waitFor()
  complete({status:'completed',output:'Filesystem   Size   Used  Avail  Use%\n/dev/root    100G    76G    24G   76%',exitCode:0})
  await check
  await page.locator('.inspection summary').click()
  assert.match(await page.locator('.inspection details pre').innerText(),/76%/)
  await capture('inspection')
  await page.locator('.proposal button').click()
  await page.locator('[data-watching]').waitFor()
  assert.deepEqual(starts.map(s => s.automatic),[true,false])
  host.ai.streamChat = async () => ({text:'当前目录占用 **5G**。'})
  complete({status:'completed',output:'5G .',exitCode:0})
  await page.locator('.markdown').filter({hasText:'当前目录占用'}).waitFor()
  assert.equal(await page.locator('.inspection summary').count(),2)
  assert.equal(await page.locator('[data-watching]').count(),0)
}

async function main() {
  const { fixture } = await import('./fixture.js')
  const browser = await chromium.launch({channel:'chrome',headless:true})
  const out = path.resolve(__dirname,'../../../.scratch/termbot-0.5.0')
  fs.mkdirSync(out,{ recursive:true })
  try {
    for (const [theme,width,locale] of [['dark',412,'zh-Hans'],['light',320,'en']]) {
      const page = await browser.newPage({ viewport:{ width,height:740 },deviceScaleFactor:2 })
      const errors = []
      page.on('pageerror', error => errors.push(error.message))
      page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
      const { host,run,reads,fills,tabs,requests } = fixture()
      host.ui.postWebMessage = payload => page.evaluate(p => window.receive(p),payload)
      await page.exposeFunction('post', run)
      await page.addInitScript(({theme,locale}) => {
        window.museterm = { theme,locale,postMessage:window.post,onMessage(cb){ window.receive = cb },onFocus(){},onOpen(){} }
      },{ theme,locale })
      await page.goto(pathToFileURL(path.resolve(__dirname,'../web/index.html')).href)
      const capture = async name => {
        assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth))
        await page.screenshot({ path:path.join(out,theme + '-' + name + '.png'),animations:'disabled' })
      }
      page.setDefaultTimeout(20000)
      const checkSelection = async count => {
        for (const id of ['picker','models']) assert.equal(await page.locator('#' + id).isHidden(),true)
        for (const id of ['attach','model']) assert.equal(await page.locator('#' + id).getAttribute('aria-expanded'),'false')
        assert.equal(await page.locator('#chips button').count(),count)
        assert.ok(await page.locator('textarea').evaluate(input => input === document.activeElement))
      }
      const pickTab = async index => {
        await page.locator('#attach').click()
        await page.locator('#options button').nth(index).click()
      }
      await page.locator('#model b').filter({hasText:'codex/team-default'}).waitFor()
      await capture('home')
      await page.locator('textarea').fill('draft')
      await pickTab(0)
      await checkSelection(1)
      assert.equal(await page.locator('textarea').inputValue(),'draft')
      assert.equal(await page.locator('#done').count(),0)
      await pickTab(0)
      await checkSelection(0)
      await pickTab(1)
      await page.locator('#attach').click()
      await page.locator('#detach').click()
      await checkSelection(0)
      assert.equal(await page.locator('textarea').inputValue(),'draft')
      await page.locator('textarea').fill('')
      await pickTab(0)
      await page.locator('#attach').click()
      await page.locator('#model').click()
      await page.locator('#picker').waitFor({ state:'hidden' })
      const fast = page.locator('.modelRow').filter({hasText:'codex/team-fast'})
      await fast.waitFor()
      const provider = page.locator('#provider')
      const menu = page.locator('#providerList')
      const options = menu.getByRole('option')
      await capture('models')
      await provider.click()
      assert.equal(await options.count(),2)
      assert.equal(await options.first().getAttribute('aria-selected'),'true')
      await capture('providers')
      await page.keyboard.press('ArrowDown')
      await page.keyboard.press('Escape')
      assert.equal(await menu.isHidden(),true)
      assert.equal(await provider.textContent(),'Local Gateway')
      assert.ok(await provider.evaluate(node => node === document.activeElement))
      await provider.press('ArrowDown')
      await page.keyboard.press('End')
      await page.keyboard.press('Enter')
      assert.equal(await provider.textContent(),'Ollama')
      assert.ok(await page.locator('#modelSearch').evaluate(node => node === document.activeElement))
      await provider.click()
      await options.first().click()
      await fast.waitFor()
      assert.equal(await menu.isHidden(),true)
      await page.locator('#modelSearch').fill('fast')
      await fast.click()
      await checkSelection(1)
      assert.equal(await page.locator('#model b').textContent(),'codex/team-fast')
      await page.locator('#chips button').click()
      await page.locator('nav button').nth(2).click()
      await page.locator('#options button').nth(0).click()
      await checkSelection(1)
      assert.equal(await page.locator('textarea').inputValue(),'')
      assert.equal(await page.locator('#send').isDisabled(),true)
      await pickTab(1)
      await checkSelection(2)
      assert.ok(await page.locator('textarea').inputValue())
      assert.equal(requests.length,0)
      assert.equal(reads.length,0)
      await page.locator('#send').click()
      await page.locator('.proposal').waitFor()
      assert.deepEqual(reads,['id-0','id-1'])
      assert.equal(requests[0].model,'codex/team-fast')
      assert.equal(requests[0].provider,'mock')
      assert.equal(fills.length,0)
      await capture('chat')
      await page.locator('.proposal button').click()
      await page.locator('.proposal button').waitFor({state:'detached'})
      assert.deepEqual(fills,[{command:'lsof -i :8080',id:'id-1'}])
      await page.locator('#reset').click()
      await page.locator('nav button').nth(1).click()
      await page.locator('.text').filter({hasText:'zsh'}).waitFor()
      assert.equal(tabs.length,4)
      await page.locator('#model').click()
      await provider.click()
      await options.last().click()
      await page.locator('.modelRow').filter({hasText:'team-local'}).waitFor()
      await page.locator('#modelSearch').fill('team/experimental')
      await page.locator('#modelSearch').press('Enter')
      await checkSelection(0)
      await page.locator('textarea').fill('test')
      await page.locator('#send').click()
      await page.locator('#model:not(:disabled)').waitFor()
      assert.equal(requests.at(-1).model,'team/experimental')
      assert.equal(requests.at(-1).provider,'secondary')
      await page.locator('#model').click()
      await page.locator('#follow').click()
      await checkSelection(0)
      assert.equal(await page.locator('#model b').textContent(),'codex/team-default')
      await page.locator('#reset').click()
      const chat = async text => {
        await page.locator('textarea').fill(text)
        await page.locator('#send').click()
        await page.locator('#model:not(:disabled)').waitFor()
      }
      const previous = requests.length
      await chat('附加第一个标签页')
      assert.equal(await page.locator('#chips button').count(),1)
      await chat('再加上第三个标签页')
      assert.equal(await page.locator('#chips button').count(),2)
      assert.equal(requests.length,previous)
      const before = reads.length
      await chat('切到第二个标签，然后看一下第二个标签的内容是什么。')
      assert.equal(requests.length,previous+1)
      assert.deepEqual(reads.slice(before),['id-1'])
      assert.equal(await page.locator('#current b').textContent(),'api-server')
      assert.equal(await page.locator('#chips button').count(),1)
      assert.match(await page.locator('#chips button').textContent(),/api-server/)
      assert.match(await page.locator('.user small').last().textContent(),/#BC52/)
      await chat('清空上下文')
      assert.equal(await page.locator('#chips button').count(),0)
      await chat('对，看一下这个标签页的内容是什么。')
      assert.deepEqual(reads.slice(before),['id-1','id-1'])
      assert.equal(await page.locator('#chips button').count(),1)
      await page.locator('#reset').click()
      const startReads = reads.length
      await chat('切到第二个标签页')
      await chat('好的')
      assert.equal(reads.length,startReads)
      await chat('这里为什么报错了')
      assert.match(await page.locator('#chips button').textContent(),/api-server/)
      assert.match(await page.locator('.user small').last().textContent(),/#BC52/)
      await chat('怎么解决？')
      assert.deepEqual(reads.slice(startReads),['id-1','id-1'])
      await host.terminal.focusTab('id-2')
      await chat('这里为什么报错了？')
      assert.deepEqual(reads.slice(startReads),['id-1','id-1','id-2'])
      assert.equal(await page.locator('#current b').textContent(),'worker')
      assert.equal(await page.locator('#chips button').count(),1)
      assert.match(await page.locator('#chips button').textContent(),/worker/)
      assert.match(await page.locator('.user small').last().textContent(),/#D913/)
      assert.equal(requests.at(-1).messages.length,2)
      await page.locator('#chips button').click()
      await chat('这里为什么报错了')
      assert.equal(await page.locator('#chips button').count(),0)
      assert.equal(reads.length,startReads+3)
      await checkMarkdown(page, host, chat, capture)
      await checkInspection(page, host, chat, capture)
      assert.deepEqual(errors,[])
      await page.close()
      console.log('Passed', theme, width, locale)
    }
  } finally { await browser.close() }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
