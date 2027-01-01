import assert from 'node:assert/strict'
import { test } from 'node:test'
import { fixture } from './fixture.js'

const question = '切到第二个标签，然后看一下第二个标签的内容是什么。'
const context = f => f.events.filter(e => e.type === 'context').at(-1)?.tabs.map(t => t.id)
const selected = f => f.tabs.find(t => t.isSelected)?.id

for (const text of [question,'切到第 2 个标签页看看输出','请切换到 api-server 并分析报错','switch to tab 2 and show its contents']) {
  test('focus and inspect only the requested tab: ' + text, async () => {
    const f = fixture()
    await f.send(text,['id-0','id-2'])
    assert.equal(selected(f),'id-1')
    assert.deepEqual(f.reads,['id-1'])
    assert.deepEqual(context(f),f.reads)
    assert.equal(f.requests.length,1)
    assert.match(f.requests[0].messages[0].content,/sample-id-1/)
    assert.match(f.requests[0].messages[0].content,/"tabNumber":2/)
    assert.equal(f.requests[0].messages.at(-1).content,text)
    assert.equal(f.fills.length,0)
  })
}

test('switching alone is local and a subsequent request resolves this tab', async () => {
  const f = fixture()
  await f.send('切到第二个标签')
  assert.equal(f.reads.length + f.requests.length,0)
  await f.send('对，看一下这个标签页的内容是什么。')
  assert.deepEqual(f.reads,['id-1'])
  assert.deepEqual(context(f),['id-1'])
})

test('a short follow-up is bound to the immediately preceding focus, not a different tab', async () => {
  const f = fixture()
  await f.run({type:'focus',id:'id-2'})
  await f.send('看看内容')
  assert.deepEqual(f.reads,['id-2'])
  await f.send('切换到第二个标签页')
  await f.host.terminal.focusTab('id-0')
  await f.send('看看内容')
  assert.equal(f.events.at(-1).code,'stale')
  assert.deepEqual(f.reads,['id-2'])
})

test('manage attachments by chat without reading any terminal or contacting AI', async () => {
  const f = fixture()
  await f.send('帮我把第二个标签页的上下文附加进来')
  assert.deepEqual(context(f),['id-1'])
  await f.send('再加上第三个标签',context(f))
  assert.deepEqual(context(f),['id-1','id-2'])
  await f.send('移除第二个标签页',context(f))
  assert.deepEqual(context(f),['id-2'])
  await f.send('附加当前标签页',context(f))
  assert.deepEqual(context(f),['id-2','id-0'])
  await f.send('清空上下文',context(f))
  assert.deepEqual(context(f),[])
  assert.equal(f.reads.length + f.requests.length,0)
  assert.equal(selected(f),'id-0')
})

test('switch and attach without sending a sample', async () => {
  const f = fixture()
  await f.send('切到第二个标签页，然后附加到上下文')
  assert.equal(selected(f),'id-1')
  assert.deepEqual(context(f),['id-1'])
  assert.equal(f.reads.length + f.requests.length,0)
})

for (const text of ['对比第一个和第二个标签页的输出','compare tabs 1 and 2','附加第一个和第二个标签页，然后分析']) {
  test('compare in spoken order without switching: ' + text, async () => {
    const f = fixture()
    await f.send(text)
    assert.deepEqual(f.reads,['id-0','id-1'])
    assert.deepEqual(context(f),f.reads)
    assert.equal(selected(f),'id-0')
    assert.equal(f.requests.length,1)
  })
}

for (const byText of [false,true]) {
  test('resume the original request after disambiguation ' + (byText ? 'by text' : 'by click'), async () => {
    const f = fixture()
    f.tabs.forEach(t => { t.title = 'rocky' })
    const text = '切到 rocky，然后看看输出'
    await f.send(text)
    const { token, tabs } = f.events.at(-1)
    assert.equal(tabs.length,3)
    assert.equal(f.reads.length + f.requests.length,0)
    f.tabs.reverse()
    if (byText) await f.send('第一个')
    else await f.run({type:'resolve',token,id:'id-0'})
    assert.equal(selected(f),'id-0')
    assert.deepEqual(f.reads,['id-0'])
    assert.equal(f.requests[0].messages.at(-1).content,text)
    await f.run({type:'resolve',token,id:'id-1'})
    assert.equal(f.requests.length,1)
  })
}

test('no fallback for mismatched target, unknown tab, or more than four tabs', async () => {
  const f = fixture()
  await f.send('切到第二个标签，然后查看第三个标签的输出')
  await f.send('分析第九个标签页',['id-0'])
  f.tabs.push(...['a','b'].map(id=>({...f.tabs[2],id})))
  await f.send('对比第一和第二和第三和第四和第五个标签页')
  assert.equal(f.events.at(-1).code,'limit')
  assert.equal(f.reads.length + f.requests.length,0)
  assert.equal(selected(f),'id-0')
})

test('failed focus and cancelled focus cannot trigger an inspection', async () => {
  const f = fixture()
  f.host.terminal.focusTab = async () => f.tabs[0]
  await f.send(question)
  assert.equal(f.events.at(-1).code,'stale')
  f.host.terminal.focusTab = async () => {
    await f.run({type:'stop'})
    return f.tabs[1]
  }
  await f.send(question)
  assert.equal(f.reads.length + f.requests.length,0)
})

test('no automatic reads for mentions, negations, or unrelated ordinals', async () => {
  const f = fixture()
  for (const text of ['怎么切到第二个标签页？','不要看第二个标签的内容','分析第一行日志','你好','解释一下这个命令']) {
    await f.send(text)
  }
  assert.equal(f.reads.length,0)
  assert.equal(selected(f),'id-0')
  await f.send('分析第二个标签里面的第一个错误')
  assert.deepEqual(f.reads,['id-1'])
})
