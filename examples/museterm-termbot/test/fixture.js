import { createTermBot } from '../worker.js'

export function fixture() {
  const tabs = ['frontend','api-server','worker'].map((title,i) => ({
    title, id: 'id-' + i, shortID: ['A012','BC52','D913'][i], isSelected: !i,
    environment: i ? 'staging' : 'local', targetKind: i ? 'ssh' : 'local'
  }))
  const events = [], reads = [], requests = [], fills = []
  const host = {
    ui: { postWebMessage(event) { events.push(structuredClone(event)) } },
    terminal: {
      async listTabs() { return { tabs: structuredClone(tabs) } },
      async getContext(id) {
        reads.push(id)
        const tab = tabs.find(t => t.id === id)
        return { ...tab, tabID:id, screenTail:'sample-' + id, recentCommands:[], workingDirectory:'private-directory' }
      },
      async focusTab(id) {
        tabs.forEach(t => { t.isSelected = t.id === id })
        return tabs.find(t => t.isSelected)
      },
      async newTab() {
        tabs.push({ ...tabs[0], id:'local-new', shortID:'A701', title:'zsh' })
        return this.focusTab('local-new')
      },
      async fill(command,id) { fills.push({ command,id }); return { ok:true } }
    },
    ai: {
      async listProviders() {
        return {
          current:{ provider:'mock', model:'codex/team-default' },
          providers:[{ id:'mock', name:'Local Gateway', configured:true },
            { id:'secondary', name:'Ollama', configured:true }, { id:'missing', configured:false }]
        }
      },
      async listModels(provider) {
        return {models: provider === 'mock' ? ['codex/team-default','codex/team-fast','codex/team-pro','local/coder'] : ['team-local']}
      },
      async streamChat(request, chunk) {
        requests.push(request)
        const text = '两个标签使用了不同的端口。\n\n**T1** 连接的是 3000，**T2** 的 API 服务监听在 8080。先在 T2 确认监听端口。\n\n\x60\x60\x60bash T2\nlsof -i :8080\n\x60\x60\x60'
        chunk(text)
        return { text }
      }
    }
  }
  const controller = createTermBot(host)
  const run = message => controller.onWebMessage(message)
  const send = (text,ids) => run({ type:'send',text,ids })
  return { host, tabs, events, reads, requests, fills, run, send }
}
