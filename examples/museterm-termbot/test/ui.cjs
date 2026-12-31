// Run with Playwright and Chrome. The worker uses synthetic terminal and model fixtures.
const { chromium } = require('playwright')
const { pathToFileURL } = require('node:url')
const path = require('node:path')
const fs = require('node:fs')
const assert = require('node:assert/strict')

async function main() {
  const { fixture } = await import('./fixture.js')
  const browser = await chromium.launch({channel:'chrome',headless:true})
  const out = path.resolve(__dirname,'../../../.scratch/termbot')
  fs.mkdirSync(out,{ recursive:true })
  try {
    for (const [theme,width,locale] of [['dark',412,'zh-Hans'],['light',320,'en']]) {
      const page = await browser.newPage({ viewport:{ width,height:740 },deviceScaleFactor:2 })
      const errors = []
      page.on('pageerror', error => errors.push(error.message))
      page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
      const { host,run,reads,fills,tabs } = fixture()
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
      page.setDefaultTimeout(3500)
      await page.locator('#model').getByText('Local model').or(page.getByText('Local model')).first().waitFor()
      await capture('home')
      await page.locator('nav button').nth(2).click()
      await page.locator('#options button').nth(0).click()
      await page.locator('#options button').nth(1).click()
      await page.locator('#done').click()
      assert.equal(reads.length,0)
      await page.locator('#send').click()
      await page.locator('.proposal').waitFor()
      assert.deepEqual(reads,['id-0','id-1'])
      assert.equal(fills.length,0)
      await capture('chat')
      await page.locator('.proposal button').click()
      await page.locator('.proposal button').waitFor({state:'detached'})
      assert.deepEqual(fills,[{command:'lsof -i :8080',id:'id-1'}])
      await page.locator('#reset').click()
      await page.locator('nav button').nth(1).click()
      await page.locator('.text').filter({hasText:'zsh'}).waitFor()
      assert.equal(tabs.length,4)
      assert.deepEqual(errors,[])
      await page.close()
      console.log('Passed', theme, width, locale)
    }
  } finally { await browser.close() }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
