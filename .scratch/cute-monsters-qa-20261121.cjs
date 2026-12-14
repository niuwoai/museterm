/* Isolated QA: run the actual HTML engine in a VM; never modify the game source. */
'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const html = fs.readFileSync(path.join(__dirname, '..', 'cute-monsters.html'), 'utf8');
const code = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const passed = [];
function check(name, run) { run(); passed.push(name); console.log('PASS: ' + name); }
function engine(storageBlocked = false, reducedMotion = false) {
  const elements = new Map();
  const drawingCalls = [];
  const drawing = new Proxy({}, {
    get(target, name) { return name in target ? target[name] : (...args) => { drawingCalls.push([name, ...args]); }; },
    set(target, name, value) { target[name] = value; drawingCalls.push(['set', name, value]); return true; }
  });
  class Element {
    constructor(tag = 'div') { this.tagName = tag.toUpperCase(); this.children = []; this.dataset = {}; this.style = {}; this.hidden = false; this.checked = false; this.handlers = new Map(); this.attributes = {}; this.parentElement = {}; this.className = ''; this.classes = new Set(); this.classList = { add: x => this.classes.add(x), remove: x => this.classes.delete(x), toggle: (x, value) => { if (value) this.classes.add(x); else this.classes.delete(x); }, contains: x => this.classes.has(x) }; }
    addEventListener(name, fn) { if (!this.handlers.has(name)) this.handlers.set(name, []); this.handlers.get(name).push(fn); }
    fire(name, event = {}) { for (const fn of this.handlers.get(name) || []) fn({ preventDefault() {}, target: this, pointerId: 1, ...event }); }
    setAttribute(name, value) { this.attributes[name] = value; }
    getAttribute(name) { return this.attributes[name]; }
    append(...children) { this.children.push(...children); }
    replaceChildren(...children) { this.children = children; }
    querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
    querySelectorAll(selector) { const all = this.children.flatMap(child => [child, ...child.querySelectorAll('*')]); if (selector === '*') return all; if (selector.startsWith('[data-')) { const name = selector.slice(6, -1); return all.filter(child => child.dataset[name] !== undefined); } if (selector.startsWith('.')) return all.filter(child => child.className.split(' ').includes(selector.slice(1))); return all.filter(child => child.tagName === 'BUTTON' && !child.hidden); }
    focus() { document.activeElement = this; }
    contains(element) { return this === element || this.querySelectorAll('*').includes(element); }
    getClientRects() { return [{}]; }
    getBoundingClientRect() { return { width: 900, height: 600, left: 0, top: 0 }; }
    getContext() { return drawing; }
    setPointerCapture() {}
    set innerHTML(value) {
      this._html = value; this.children = [];
      for (const match of value.matchAll(/<button\b([^>]*)>/g)) {
        const button = new Button(); const attrs = match[1];
        for (const attribute of attrs.matchAll(/([\w-]+)="([^"]*)"/g)) { const [,key,text] = attribute; button.attributes[key] = text; if (key === 'id') { button.id = text; elements.set(text, button); } else if (key === 'class') button.className = text; else if (key.startsWith('data-')) button.dataset[key.slice(5)] = text; }
        this.children.push(button);
      }
    }
    get innerHTML() { return this._html || ''; }
  }
  class Button extends Element { constructor() { super('button'); } }
  class Input extends Element {}
  class TextArea extends Element {}
  const get = id => { if (!elements.has(id)) { const element = /Button$|touchDash|touchAttack/.test(id) ? new Button() : new Element(id === 'arena' ? 'canvas' : 'div'); element.id = id; elements.set(id, element); } return elements.get(id); };
  const directions = ['ArrowUp','ArrowLeft','ArrowDown','ArrowRight'].map(key => { const el = new Button(); el.dataset.key = key; return el; });
  const document = new Element('document'); document.body = new Element('body'); document.documentElement = { lang: 'zh-CN' }; document.hidden = false;
  document.getElementById = get;
  document.createElement = tag => tag === 'button' ? new Button() : new Element(tag);
  document.querySelectorAll = selector => selector === '[data-key]' ? directions : [];
  get('autoAttack').checked = true;
  get('welcomeTemplate')._html = html.match(/<template id="welcomeTemplate">([\s\S]*?)<\/template>/)[1];
  const window = new Element('window'); const callbacks = []; const storage = new Map();
  const motionPreference = new Element();
  motionPreference.matches = reducedMotion;
  const context = { window, document, console, Math, Object, String, Number, Array, Set, Map, Infinity, JSON, performance: { now: () => 0 }, getComputedStyle: () => ({ fontFamily: 'sans-serif' }), matchMedia: () => motionPreference, requestAnimationFrame: fn => { callbacks.push(fn); return callbacks.length; }, ResizeObserver: class { observe() {} }, HTMLInputElement: Input, HTMLTextAreaElement: TextArea, HTMLButtonElement: Button, localStorage: { getItem(key) { if (storageBlocked) throw new Error('QA storage disabled'); return storage.get(key) || null; }, setItem(key, value) { if (storageBlocked) throw new Error('QA storage disabled'); storage.set(key, value); } } };
  window.devicePixelRatio = 2;
  const exposed = `window.__qa = {startGame,update,frame,drawBackground,drawHitEffects,attack,dash,hurt,collect,offerUpgrade,showSelect,showStory,setState,beginWave,controls,touchPointers,UPGRADES,STAGES,get player(){return player;},get enemies(){return enemies;},set enemies(value){enemies=value;},get drops(){return drops;},get state(){return state;},get stage(){return stage;},get wave(){return wave;},set wave(value){wave=value;},get elapsed(){return elapsed;},get upgradeChoices(){return upgradeChoices;},get xp(){return xp;},set xp(value){xp=value;},get xpNeed(){return xpNeed;},get spawnLeft(){return spawnLeft;},set spawnLeft(value){spawnLeft=value;},get attackHeld(){return attackHeld;},loadProgress};`;
  const instrumented = code.replace(/\}\)\(\);\s*$/, exposed + '\n})();');
  assert.notEqual(instrumented, code, 'QA exposes isolated engine');
  vm.runInNewContext(instrumented, context, { timeout: 5000 });
  return { qa: window.__qa, window, document, get, directions, motionPreference, snapshot: () => window.forestAdventure.snapshot(), storage, hitTrace: () => { drawingCalls.length = 0; window.__qa.drawHitEffects(); return [...drawingCalls]; }, backgroundTrace: () => { drawingCalls.length = 0; window.__qa.drawBackground(); return JSON.stringify(drawingCalls); } };
}
check('offline single HTML: no external assets or network APIs', () => {
  assert.ok(!/<script\b[^>]*\bsrc\s*=/i.test(html)); assert.ok(!/<(?:link|img)\b[^>]*\b(?:href|src)\s*=\s*["']https?:/i.test(html)); assert.ok(!/\bfetch\s*\(|XMLHttpRequest|WebSocket\s*\(/.test(code));
});
const e = engine(), q = e.qa;
check('story, localized rabbit artwork, and read-only snapshot initialize', () => { assert.equal(e.snapshot().state, 'story'); assert.equal(e.snapshot().player.hp, 5); assert.equal(e.window.forestAdventure.version, '1.2.0-rc1'); assert.ok(!html.includes('糯米')); assert.ok(html.includes('welcome-hop')); assert.ok(!e.get('dialog').innerHTML.includes('undefined')); });
check('story action opens all three level buttons', () => { e.get('storyStart').onclick(); assert.equal(q.state, 'select'); assert.equal(e.get('dialog').querySelectorAll('[data-stage]').length, 3); });
check('each selectable button starts its actual independent level', () => { for (let i=0;i<3;i++) { q.showSelect(); e.get('dialog').querySelectorAll('[data-stage]')[i].onclick(); assert.equal(q.stage, i); assert.equal(q.wave, 1); assert.equal(q.state, 'playing'); assert.equal(q.spawnLeft, q.STAGES[i].count[0]); } });
check('keyboard movement works and diagonal speed is normalized', () => { q.startGame(0); const x=q.player.x,y=q.player.y; q.controls.add('KeyD');q.update(.1);assert.ok(Math.abs(q.player.x-x-17.6)<1e-6);q.startGame(0);q.controls.add('KeyD');q.controls.add('KeyS');q.update(.1);assert.ok(Math.abs(Math.hypot(q.player.x-x,q.player.y-y)-17.6)<1e-6); });
check('manual melee damages targets once per attack cooldown', () => { q.startGame(0);q.spawnLeft=1; const target={type:'slime',x:q.player.x+55,y:q.player.y,r:21,hp:5,maxHp:5,speed:0,kx:0,ky:0,flash:0,age:0,phase:0};q.enemies=[target];q.attack(true);assert.equal(target.hp,3.5);q.attack(true);assert.equal(target.hp,3.5); });
check('automatic attack defeats enemies and stars are actually collected', () => { q.startGame(0);q.spawnLeft=1;q.enemies=[{type:'slime',x:q.player.x+35,y:q.player.y,r:21,hp:1,maxHp:1,speed:0,kx:0,ky:0,flash:0,age:0,phase:0}];q.update(.01);assert.equal(e.snapshot().kills,1);for(let i=0;i<120;i++)q.update(1/60);assert.ok(e.snapshot().stars>=1); });
check('only landed swings paint damage, with a distinct lethal hit marker', () => {
  const h = engine();
  h.qa.startGame(0);
  h.qa.attack(true);
  assert.deepEqual(h.hitTrace(), []);
  h.qa.player.attackTimer = 0;
  const target = {type:'slime',x:h.qa.player.x+55,y:h.qa.player.y,r:21,hp:2.5,maxHp:2.5,speed:0,kx:0,ky:0,flash:0,age:0,phase:0};
  h.qa.enemies = [target];
  h.qa.attack(true);
  h.qa.attack(true);
  assert.deepEqual(h.hitTrace().filter(call => call[0]==='fillText').map(call => call[1]), ['−1.5']);
  assert.equal(target.hp, 1);
  h.qa.player.attackTimer = 0;
  h.get('autoAttack').checked = false;
  h.qa.attack(true);
  h.qa.update(.01);
  const calls = h.hitTrace();
  assert.deepEqual(calls.filter(call => call[0]==='fillText').map(call => call[1]), ['−1.5','−1']);
  assert.ok(calls.some(call => call[0]==='set'&&call[1]==='fillStyle'&&call[2]==='#f3cf72'));
  assert.equal(h.snapshot().kills, 1);
  h.qa.setState('paused');
  h.qa.update(1);
  assert.deepEqual(h.hitTrace(), calls);
  h.qa.setState('playing');
  for(let frame=0;frame<30;frame++)h.qa.update(1/60);
  assert.deepEqual(h.hitTrace(), []);
});
check('reduced motion keeps hit markers stationary and replay clears them', () => {
  const h = engine(false,true);
  h.qa.startGame(0);
  h.qa.enemies = [{type:'slime',x:h.qa.player.x+55,y:h.qa.player.y,r:21,hp:2.5,maxHp:2.5,speed:0,kx:0,ky:0,flash:0,age:0,phase:0}];
  h.qa.attack(false);
  const calls = h.hitTrace();
  assert.ok(calls.some(call => call[0]==='fillText'&&call[1]==='−1.5'));
  h.qa.update(.05);
  assert.deepEqual(h.hitTrace(), calls);
  h.qa.startGame(0);
  assert.deepEqual(h.hitTrace(), []);
});
check('a wave-ending hit displays before the upgrade or victory dialog', () => {
  for(const [wave,result] of [[1,'upgrade'],[3,'victory']]){
    const h = engine();
    h.qa.startGame(2);
    h.qa.player.y = 209;
    h.qa.wave = wave;
    h.qa.spawnLeft = 0;
    h.qa.enemies = [{type:'boss',x:480,y:155,r:43,hp:1,maxHp:46,speed:0,kx:0,ky:0,flash:0,age:0,phase:0,attack:3,warning:0}];
    h.qa.attack(true);
    h.qa.update(.01);
    assert.equal(h.qa.state, 'playing');
    const label = h.hitTrace().find(call => call[0]==='fillText');
    assert.ok(label&&label[3]>155, 'top-of-arena label appears below the enemy');
    const elapsed = h.qa.elapsed;
    h.qa.update(.1);
    assert.equal(h.qa.state, 'playing');
    assert.equal(h.qa.elapsed, elapsed);
    const moving = h.hitTrace();
    h.motionPreference.fire('change',{matches:true});
    const still = h.hitTrace();
    assert.notDeepEqual(moving, still);
    h.qa.update(.3);
    assert.equal(h.qa.state, result);
    assert.deepEqual(h.hitTrace(), []);
  }
});
check('damage invulnerability and dash cooldown prevent repeated hits', () => { q.startGame(0);q.hurt();assert.equal(q.player.hp,4);q.hurt();assert.equal(q.player.hp,4);q.player.invulnerable=0;q.dash();const cool=q.player.dashCool;assert.ok(cool>0);q.hurt();assert.equal(q.player.hp,4);q.dash();assert.equal(q.player.dashCool,cool); });
check('pause freezes simulation time, player and spawn progress', () => { q.startGame(1);q.setState('paused');const before=e.snapshot();for(let i=0;i<120;i++)q.update(1/60);const after=e.snapshot();assert.equal(after.elapsed,before.elapsed);assert.equal(after.player.x,before.player.x);assert.equal(after.spawnLeft,before.spawnLeft); });
check('upgrade has 3 distinct choices and freezes simulation', () => { q.startGame(0);q.offerUpgrade(false);assert.equal(q.state,'upgrade');assert.equal(new Set(q.upgradeChoices).size,3);const time=q.elapsed;q.update(1);assert.equal(q.elapsed,time);const index=q.upgradeChoices[0];const original={...q.player};q.xp=q.xpNeed;e.get('dialog').querySelectorAll('[data-upgrade]')[0].onclick();assert.equal(q.state,'playing');assert.ok(Object.keys(original).some(key=>q.player[key]!==original[key]));assert.equal(e.snapshot().level,2); });
check('XP threshold opens a real upgrade selection', () => { q.startGame(0);q.xp=q.xpNeed;q.update(.01);assert.equal(q.state,'upgrade'); });
check('each wave clear offers an upgrade then advances one wave', () => { q.startGame(0);q.spawnLeft=0;q.enemies=[];q.update(.01);assert.equal(q.state,'upgrade');e.get('dialog').querySelectorAll('[data-upgrade]')[0].onclick();assert.equal(q.wave,2);assert.equal(q.spawnLeft,q.STAGES[0].count[1]);assert.equal(q.state,'playing'); });
check('all three levels independently reach victory at their third wave', () => { for(let stage=0;stage<3;stage++){q.startGame(stage);q.wave=3;q.spawnLeft=0;q.enemies=[];q.update(.01);assert.equal(q.state,'victory');assert.equal(q.stage,stage);assert.ok(e.get('dialog').innerHTML.includes('返回选关'));} });
check('only the final level spawns a third-wave mushroom boss', () => { for(let stage=0;stage<3;stage++){q.startGame(stage);q.wave=3;q.beginWave();assert.equal(q.enemies.some(x=>x.type==='boss'),stage===2);} });
check('boss death is processed before final victory and credits stars', () => { q.startGame(2);q.wave=3;q.beginWave();q.spawnLeft=0;q.enemies.forEach(enemy=>enemy.hp=0);q.update(.01);assert.equal(q.state,'victory');assert.equal(e.snapshot().kills,1);assert.equal(e.snapshot().stars,12);assert.equal(e.snapshot().record,12); });
check('health depletion triggers defeat and original-level replay resets run', () => { q.startGame(1);q.player.hp=1;q.hurt();assert.equal(q.state,'defeat');e.get('replayButton').onclick();assert.equal(q.stage,1);assert.equal(q.state,'playing');assert.equal(q.player.hp,5);assert.equal(e.snapshot().stars,0);assert.equal(e.snapshot().kills,0); });
check('victory/defeat can return to level selection', () => { q.player.hp=1;q.player.invulnerable=0;q.hurt();e.get('resultSelect').onclick();assert.equal(q.state,'select');assert.equal(e.get('dialog').querySelectorAll('[data-stage]').length,3); });
check('touch cancellation and lost pointer capture release movement and attack', () => { q.startGame(0);const right=e.directions[3];right.fire('pointerdown',{pointerId:7});assert.ok(q.controls.has('ArrowRight'));right.fire('pointercancel',{pointerId:7});assert.ok(!q.controls.has('ArrowRight'));right.fire('pointerdown',{pointerId:8});right.fire('lostpointercapture',{pointerId:8});assert.ok(!q.controls.has('ArrowRight'));e.get('touchAttack').fire('pointerdown');assert.equal(q.attackHeld,true);e.get('touchAttack').fire('pointercancel');assert.equal(q.attackHeld,false); });
check('window blur pauses and clears held keys', () => { q.startGame(0);q.controls.add('KeyD');e.window.fire('blur');assert.equal(q.state,'paused');assert.equal(q.controls.size,0); });
check('unavailable local storage does not stop starting, playing or finishing', () => { const b=engine(true);assert.equal(b.snapshot().storageWritable,false);b.qa.startGame(0);b.qa.wave=3;b.qa.spawnLeft=0;b.qa.enemies=[];b.qa.update(.01);assert.equal(b.qa.state,'victory'); });
check('Escape closes help and restores every originating screen', () => {
  const h=engine();
  for (const origin of ['story','select','paused','upgrade','victory','defeat']) {
    if(origin==='upgrade')h.qa.offerUpgrade(true); else h.qa.setState(origin);
    const choices=Array.from(h.qa.upgradeChoices),wave=h.qa.wave;
    h.get('helpButton').onclick();assert.equal(h.qa.state,'help');
    h.window.fire('keydown',{code:'Escape',repeat:false});assert.equal(h.qa.state,origin);
    assert.deepEqual(Array.from(h.qa.upgradeChoices),choices);assert.equal(h.qa.wave,wave);
  }
});
check('both help close buttons preserve the original screen', () => {
  const h=engine();
  for(const id of ['closeHelp','dismissHelp'])for(const origin of ['story','select','paused','upgrade','victory','defeat']){
    if(origin==='upgrade')h.qa.offerUpgrade(false);else h.qa.setState(origin);
    h.get('helpButton').onclick();assert.equal(typeof h.get(id).onclick,'function');h.get(id).onclick();assert.equal(h.qa.state,origin);
  }
});
check('clicking help again closes it without losing the adventure', () => {
  const h=engine();h.qa.startGame(2);h.qa.controls.add('KeyD');const before=h.snapshot();
  h.get('helpButton').onclick();assert.equal(h.qa.state,'help');assert.equal(h.qa.controls.size,0);
  h.qa.update(1);assert.equal(h.snapshot().elapsed,before.elapsed);assert.equal(h.snapshot().player.x,before.player.x);
  h.get('helpButton').onclick();assert.equal(h.qa.state,'paused');assert.equal(h.qa.stage,2);
  h.get('resumeButton').onclick();assert.equal(h.qa.state,'playing');assert.equal(h.qa.stage,2);
});
check('help keyboard close ignores key repeat and keeps P from resuming combat', () => {
  const h=engine();h.qa.startGame(1);h.get('helpButton').onclick();
  h.window.fire('keydown',{code:'Escape',repeat:true});assert.equal(h.qa.state,'help');
  h.window.fire('keydown',{code:'KeyP',repeat:false});assert.equal(h.qa.state,'help');
  h.window.fire('keydown',{code:'Escape',repeat:false});assert.equal(h.qa.state,'paused');
});
check('each selected level produces distinct background geometry and palette', () => {
  const h=engine(),geometry=[],palettes=[];
  for(const stage of [2,0,1,2]){
    h.qa.startGame(stage);h.qa.setState('paused');
    const calls=JSON.parse(h.backgroundTrace());
    geometry.push(JSON.stringify(calls.filter(call=>call[0]!=='set')));
    palettes.push(JSON.stringify(calls.filter(call=>call[0]==='set'&&call[1]==='fillStyle')));
  }
  assert.equal(new Set(geometry).size,3);assert.equal(new Set(palettes).size,3);
  assert.equal(geometry[0],geometry[3]);assert.equal(palettes[0],palettes[3]);
});
check('background rendering preserves gameplay and survives pause, upgrade and replay', () => {
  const h=engine();
  for(let stage=0;stage<3;stage++){
    h.qa.startGame(stage);h.qa.setState('paused');const before=JSON.stringify(h.snapshot()),baseline=h.backgroundTrace();
    assert.equal(JSON.stringify(h.snapshot()),before);
    for(const state of ['paused','upgrade','victory','defeat']){
      h.qa.setState(state);assert.equal(h.backgroundTrace(),baseline);
    }
    h.qa.startGame(stage);h.qa.setState('paused');assert.equal(h.backgroundTrace(),baseline);
  }
});
check('reduced motion keeps each scene decoration still as simulation time advances', () => {
  const h=engine(false,true);
  for(let stage=0;stage<3;stage++){
    h.qa.startGame(stage);const before=h.backgroundTrace();h.qa.update(.1);assert.equal(h.backgroundTrace(),before);
  }
});
check('journal keeps visited and cleared progress outside an active run', () => {
  const h = engine();
  assert.equal(h.get('stageName').textContent, '尚未出发');
  h.qa.showSelect();
  assert.equal(h.get('dialog').innerHTML.includes('尚未出发'), true);
  h.qa.startGame(0);
  h.qa.showSelect();
  assert.equal(h.get('stageName').textContent, '已经玩过');
  assert.equal(h.get('dialog').innerHTML.includes('已经玩过'), true);
  assert.equal(h.storage.get('gummy-forest-stages-v1'), '[1,0,0]');
  h.qa.startGame(0); h.qa.wave = 3; h.qa.spawnLeft = 0; h.qa.enemies = []; h.qa.update(.01);
  h.qa.showStory();
  assert.equal(h.get('stageName').textContent, '1 关通关 · 0 关玩过');
  h.qa.startGame(0); h.qa.player.hp = 1; h.qa.hurt();
  h.qa.showSelect();
  assert.equal(h.snapshot().stageProgress.join(','), '2,0,0');
  const reopened = engine();
  reopened.storage.set('gummy-forest-stages-v1', '[2,1,0]');
  reopened.qa.loadProgress();
  reopened.qa.showSelect();
  assert.equal(reopened.snapshot().stageProgress.join(','), '2,1,0');
  assert.equal(reopened.get('stageName').textContent, '1 关通关 · 1 关玩过');
  const htmlText = reopened.get('dialog').innerHTML;
  assert.equal(htmlText.includes('已经通关'), true);
  assert.equal(htmlText.includes('已经玩过'), true);
  assert.equal(htmlText.includes('尚未出发'), true);
  const blocked = engine(true);
  blocked.qa.startGame(1);
  assert.equal(blocked.snapshot().storageWritable, false);
  assert.equal(blocked.snapshot().stageProgress.join(','), '0,1,0');
});
check('background canvas transforms are balanced and coordinates stay finite', () => {
  const h=engine();
  for(let stage=0;stage<3;stage++){
    h.qa.startGame(stage);let depth=0;
    for(const call of JSON.parse(h.backgroundTrace())){
      if(call[0]==='save')depth++;
      if(call[0]==='restore')depth--;
      assert.ok(depth>=0,'background must not pop the actor transform');
      for(const arg of call.slice(1))if(typeof arg==='number')assert.ok(Number.isFinite(arg),'finite Canvas coordinates');
    }
    assert.equal(depth,0,'background must restore all local transforms');
  }
});
console.log(JSON.stringify({passed:passed.length,checks:passed},null,2));
