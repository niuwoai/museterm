import assert from 'node:assert/strict'
import { test } from 'node:test'
import { fixture } from './fixture.js'

test('local actions never read screens or contact a model', async () => {
  const f = fixture()
  for (const text of ['列出所有标签页', '切到第 2 个标签', 'switch to tab 3', '/go #A012', '切换到 api-server', '新建本地标签页']) {
    await f.send(text)
  }
  assert.deepEqual(f.events.filter(e => e.type === 'moved').map(e => e.tab.id), ['id-1','id-2','id-0','id-1','local-new'])
  assert.equal(f.requests.length + f.reads.length,0)
})

test('ambiguous tab names require explicit choice', async () => {
  const f = fixture()
  await f.send('切换到 SSH')
  assert.equal(f.events.at(-1).type,'list')
  assert.ok(f.tabs[0].isSelected)
})

test('identical display-only snippets cannot claim a later target', async () => {
  const f = fixture()
  const fence = '\x60\x60\x60'
  f.host.ai.streamChat = async () => ({text:[fence+'text','pwd',fence,fence+'bash T2','pwd',fence].join('\n')})
  await f.send('compare',['id-0','id-1'])
  const cards = f.events.at(-1).cards
  assert.equal(cards.length,1)
  assert.equal(cards[0].blockIndex,1)
  assert.equal(cards[0].target.id,'id-1')
})

test('chat does not attach terminals by default and does not inherit another scope', async () => {
  const f = fixture()
  await f.send('compare',['id-1','id-0'])
  await f.send('hello')
  assert.deepEqual(f.reads,['id-1','id-0'])
  assert.match(JSON.stringify(f.requests[0]),/sample-id-1.*sample-id-0/)
  assert.doesNotMatch(JSON.stringify(f.requests[0]),/private-directory|api-server|frontend|worker/)
  assert.deepEqual(f.requests[1].messages,[{ role:'user',content:'hello' }])
  assert.deepEqual(f.events.at(-1).cards,[])
})

test('only reviews a real pending command for the UUID captured at send time', async () => {
  const f = fixture()
  await f.send('compare',['id-0','id-1'])
  const [{ token }] = f.events.at(-1).cards
  assert.equal(f.fills.length,0)
  f.tabs.reverse()
  await f.run({type:'review', token, command:'ignored', id:'id-2'})
  await f.run({type:'review', token})
  assert.deepEqual(f.fills,[{ command:'lsof -i :8080',id:'id-1' }])
  assert.ok(f.tabs.find(t => t.isSelected).id === 'id-1')
})

for (const change of ['closed','environment','cancel','clear']) {
  test('does not report a write after ' + change, async () => {
    const f = fixture()
    await f.send('compare',['id-0','id-1'])
    const [{ token }] = f.events.at(-1).cards
    if (change === 'closed') f.tabs[1].id = 'different'
    if (change === 'environment') f.tabs[1].environment = 'production'
    if (change === 'cancel') f.host.terminal.fill = async () => ({ok:false})
    if (change === 'clear') await f.run({type:'clear'})
    await f.run({type:'review',token})
    assert.equal(f.fills.length,0)
    assert.equal(f.events.at(-1).code,change === 'cancel' ? 'declined' : 'stale')
  })
}

test('untrusted model output cannot run actions or suggest multiline or ambiguous commands', async () => {
  const f = fixture()
  const fence = '\x60\x60\x60'
  for (const body of ['bash\npwd','bash T3\npwd','bash T1\npwd\nls','sh T1\nls\rpwd','zsh T1\nls\u2028pwd','bash T1\na\tb','sh T1\nls\u001B[A']) {
    f.host.ai.streamChat = async () => ({text:'新建标签\n' + fence + body + '\n' + fence})
    await f.send('explain',['id-0','id-1'])
    assert.deepEqual(f.events.at(-1).cards,[])
  }
  assert.equal(f.tabs.length,3)
  assert.equal(f.fills.length,0)
})

test('no fallback when attachment vanishes or context identity mismatches', async () => {
  const f = fixture()
  await f.send('explain',['unknown'])
  f.host.terminal.getContext = async () => ({ tabID:'id-2' })
  await f.send('explain',['id-0'])
  assert.equal(f.requests.length,0)
  assert.equal(f.events.filter(e => e.code === 'stale').length,2)
})

test('stop discards late chunks and proposed commands', async () => {
  const f = fixture()
  const original = f.host.ai.streamChat
  f.host.ai.streamChat = async (...args) => {
    await f.run({ type:'stop' })
    return original(...args)
  }
  await f.send('compare',['id-0','id-1'])
  assert.deepEqual(f.events.map(e => e.type),['tabs'])
})
