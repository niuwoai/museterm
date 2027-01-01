import assert from 'node:assert/strict'
import { test } from 'node:test'
import { fixture } from './fixture.js'

function inspection(status = 'watching') {
  const f = fixture()
  const starts = [], cancellations = []
  f.tabs.forEach(tab => Object.assign(tab,{runID:'run-' + tab.id,inputRevision:'fresh'}))
  Object.assign(f.host.terminal, {
    async beginInspection(options) {
      starts.push(options)
      return { status:options.automatic ? status : 'watching', id:'ticket' }
    },
    async waitInspection(id) {
      assert.equal(id,'ticket')
      return { status:'completed', output:'sample command output', exitCode:1, truncated:true }
    },
    async cancelInspection(id) { cancellations.push(id) }
  })
  return { ...f, starts, cancellations }
}

for (const [text, command, target] of [
  ['帮我看一下磁盘的占有量','/bin/df -h','id-0'],
  ['检查一下磁盘空间','/bin/df -h','id-0'],
  ['在第二个标签页查看磁盘占用','/bin/df -h','id-1'],
  ['切到第二个标签，然后查看 README.md','/usr/bin/head -c 4096 README.md','id-1'],
  ['read /etc/os-release','/usr/bin/head -c 4096 /etc/os-release','id-0'],
  ['run pwd','/bin/pwd','id-0']
]) {
  test('runs one requested check and analyzes only its receipt: ' + text, async () => {
    const f = inspection()
    await f.send(text)
    assert.deepEqual(f.starts,[{tabID:target, runID:'run-' + target, inputRevision:'fresh',
      environment:target === 'id-0' ? 'local' : 'staging', command, automatic:true}])
    assert.equal(f.reads.length,0)
    assert.equal(f.requests.length,1)
    assert.match(f.requests[0].messages.at(-1).content,/"exitCode":1.*sample command output.*"truncated":true/)
    assert.equal(f.events.at(-1).type,'answer')
  })
}

test('never infers consent from proposals, negations, compound commands or multiple targets', async () => {
  const f = inspection()
  f.host.ai.streamChat = async () => ({text:'\x60\x60\x60bash T1\n/bin/df -h\n\x60\x60\x60'})
  for (const text of ['怎么查看磁盘占用','不要执行 df -h','df -h > out','df -h; pwd','解释一下这条命令']) {
    await f.send(text)
    assert.equal(f.events.at(-1).cards.length,1)
  }
  await f.send('看看磁盘占用',['id-0','id-1'])
  assert.equal(f.events.at(-1).code,'singleTab')
  assert.equal(f.starts.length,0)
})

test('manual flow waits for native review, pins the target and analyzes on completion once', async () => {
  const f = inspection('review')
  await f.run({type:'send', text:'查看磁盘占用',ids:['id-1'],choice:{provider:'secondary',model:'custom'}})
  const { card } = f.events.at(-1)
  assert.equal(f.requests.length,0)
  await f.run({type:'review',token:card.token,id:'id-2',command:'ignored'})
  assert.deepEqual(f.starts[1],{...f.starts[0],automatic:false})
  assert.equal(f.events.filter(e => e.type === 'receipt').length,1)
  assert.equal(f.requests[0].model,'custom')
  assert.equal(f.requests[0].provider,'secondary')
  await f.run({type:'review',token:card.token})
  assert.equal(f.starts.length,2)
})

test('a reviewed model proposal gets a callback, never a second automatic execution', async () => {
  const f = inspection()
  await f.send('对比两个服务',['id-0','id-1'])
  const [card] = f.events.at(-1).cards
  await f.run({type:'review',token:card.token})
  assert.equal(f.starts.length,1)
  assert.equal(f.starts[0].automatic,false)
  assert.equal(f.requests.length,2)
  assert.match(f.requests.at(-1).messages.at(-1).content,/sample command output/)
})

for (const change of ['clear','stop','timeout','changed','restart','closed']) {
  test('no late output or analysis after ' + change, async () => {
    const f = inspection()
    f.host.terminal.waitInspection = async () => {
      if (['clear','stop'].includes(change)) await f.run({type:change})
      if (change === 'restart') f.tabs[0].runID = 'different'
      if (change === 'closed') f.tabs.shift()
      return { status:['timeout','changed'].includes(change) ? change : 'completed', output:'unrelated', exitCode:0 }
    }
    await f.send('df -h')
    assert.equal(f.requests.length,0)
    assert.doesNotMatch(JSON.stringify(f.events),/unrelated/)
    if (['clear','stop'].includes(change)) assert.deepEqual(f.cancellations,['ticket'])
  })
}
