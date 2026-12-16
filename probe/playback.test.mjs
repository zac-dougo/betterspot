import test from 'node:test'
import assert from 'node:assert/strict'
import vm from 'node:vm'
import { readFileSync } from 'node:fs'

test('blocked audio stays visible and Resume reactivates audio before resuming', async () => {
  const html = readFileSync(new URL('./index.html', import.meta.url), 'utf8')
  const elements = {}, listeners = {}, calls = []
  const getElementById = id => elements[id] ??= {}
  class Player {
    addListener(name, cb) { listeners[name] = cb }
    async connect() { return true }
    async activateElement() { calls.push('activate') }
    async resume() { calls.push('resume') }
    async pause() { calls.push('pause') }
  }
  const window = {}
  const context = {
    window, Spotify:{Player}, performance, URLSearchParams,
    location:{search:'?code=test&state=test'}, history:{replaceState(){}},
    sessionStorage:{getItem:()=> '{"state":"test"}',removeItem(){}},
    document:{getElementById,createElement:()=>({}),head:{append(){}}},
    fetch:async url => {
      if (url.includes('/api/token')) return {ok:true,json:async()=>({})}
      listeners.autoplay_failed()
      return {ok:true,status:204}
    }
  }
  await vm.runInNewContext(html.split('<script>')[1].split('</script>')[0] + ';connect()',context)
  window.onSpotifyWebPlaybackSDKReady()
  listeners.ready({device_id:'test'})
  getElementById('track').value = 'spotify:track:69kOkLUCkxIZYexIgSG8rq'
  await elements.player.onsubmit({preventDefault(){}})
  assert.match(elements.status.textContent,/blocked audio/)
  const state = paused => listeners.player_state_changed({paused,position:0,track_window:{}})
  state(true)
  await elements.toggle.onclick()
  state(false)
  state(true)
  assert.deepEqual(calls,['activate','activate','resume'])
  assert.equal(elements.toggle.textContent,'Resume')
})

test('copy takes the displayed log and selects it if clipboard access fails', async () => {
  const html = readFileSync(new URL('./index.html', import.meta.url), 'utf8')
  const elements = {}
  let copied, selected
  const clipboard = {writeText: async text => { copied = text }}
  const context = {
    window:{}, navigator:{clipboard}, performance, location:{pathname:'/'},
    document:{getElementById:id => elements[id] ??= {}}
  }
  vm.runInNewContext(html.split('<script>')[1].split('</script>')[0], context)
  context.trace('Playing')
  context.trace('Paused')
  assert.equal(elements.copy.disabled, false)
  await elements.copy.onclick()
  assert.equal(copied, elements.events.textContent)
  assert.match(copied, /Playing\n.*Paused/)
  assert.equal(elements.feedback.textContent, 'Copied!')
  clipboard.writeText = async () => { throw Error('Denied') }
  elements.manual.focus = () => {}
  elements.manual.select = () => { selected = elements.manual.value }
  await elements.copy.onclick()
  assert.equal(elements.manual.hidden, false)
  assert.equal(selected, copied)
})

test('native bridge forwards player state and refreshes credentials before queue playback', async () => {
  const html = readFileSync(new URL('./index.html', import.meta.url), 'utf8')
  const messages = [], listeners = {}, elements = {}
  const window = {webkit:{messageHandlers:{
    betterspot:{postMessage:m=>messages.push(m)},
    betterspotAuth:{postMessage: async data => {
      tokenCount++
      assert.equal(data.clientID, 'test')
      if (tokenCount === 1) {
        assert.equal(data.code, 'test')
        assert.equal(data.verifier, 'proof')
      } else {
        assert.deepEqual(Object.keys(data),['clientID'])
      }
      return {access_token:'token'+tokenCount, expires_in:3600}
    }}
  }}}
  let renew, play, tokenCount = 0
  class Player {
    addListener(type, fn) { listeners[type] = fn }
    async connect() { return true }
    async activateElement() {}
  }
  const context = {
    window, Spotify:{Player}, performance, URLSearchParams,
    location:{search:'?code=test&state=test'}, history:{replaceState(){}},
    sessionStorage:{getItem:()=> '{"state":"test","client_id":"test","verifier":"proof"}', removeItem(){}},
    document:{getElementById:id => elements[id] ??= {parentElement:{}},
      body:{classList:{add(){}}},createElement:()=>({}),head:{append(){}}},
    setTimeout:cb=>{ renew = cb },
    fetch:async (url, options) => {
      assert.ok(!url.includes('/api/token'))
      play = {url, options}
      return {ok:true,status:204}
    }
  }
  await vm.runInNewContext(html.split('<script>')[1].split('</script>')[0] + ';connect()',context)
  elements.client.value = 'test'
  window.onSpotifyWebPlaybackSDKReady()
  listeners.ready({device_id:'mac'})
  await renew()
  await renew()
  const uris = ['spotify:track:first','spotify:track:second']
  assert.equal(await window.control('play',uris),true)
  assert.equal(play.options.headers.Authorization,'Bearer token3')
  assert.ok(play.url.endsWith('device_id=mac'))
  assert.deepEqual(JSON.parse(play.options.body),{uris})
  await window.control('enqueue',uris[1])
  assert.equal(play.options.method,'POST')
  assert.equal(play.options.headers.Authorization,'Bearer token3')
  const target = new URL(play.url)
  assert.equal(target.pathname,'/v1/me/player/queue')
  assert.equal(target.searchParams.get('uri'),uris[1])
  assert.equal(target.searchParams.get('device_id'),'mac')
  context.fetch = async () => ({ok:false,status:404})
  assert.equal(await window.control('play',uris),'deviceMissing')
  await assert.rejects(window.control('enqueue',uris[1]),/404/)
  context.fetch = async () => ({ok:false,status:403})
  await assert.rejects(window.control('play',uris),/403/)
  await assert.rejects(window.control('enqueue',uris[1]),/403/)
  listeners.player_state_changed({paused:false,position:1200,duration:155000,
    track_window:{current_track:{id:'first',name:'First',artists:[{name:'A'}]}}})
  assert.equal(messages.at(-1).id,'first')
  assert.equal(messages.at(-1).position,1200)
  assert.equal(tokenCount,3)
  assert.doesNotMatch(JSON.stringify(messages),/token[123]|refresh/)
  assert.doesNotMatch(await window.control('diagnostics'),/token[123]|refresh/)
})

test('restore launches the SDK only with a saved login and handles revoked sessions', async () => {
  const html = readFileSync(new URL('./index.html', import.meta.url), 'utf8')
  const elements = {}, messages = []
  let saved = null, renew
  const window = {webkit:{messageHandlers:{
    betterspot:{postMessage:m=>messages.push(m)},
    betterspotAuth:{postMessage:async()=>saved}
  }}}
  const context = {
    window, performance, location:{}, setTimeout:cb=>{renew=cb},
    document:{getElementById:id=>elements[id] ??= {parentElement:{}},
      body:{classList:{add(){}}},createElement:()=>({}),head:{append(){}}}
  }
  vm.runInNewContext(html.split('<script>')[1].split('</script>')[0],context)
  await context.restore()
  assert.equal(elements.login.hidden,false)
  assert.equal(window.onSpotifyWebPlaybackSDKReady,undefined)
  saved = {access_token:'short-lived',expires_in:3600}
  await context.restore()
  assert.equal(elements.login.hidden,true)
  assert.equal(typeof window.onSpotifyWebPlaybackSDKReady,'function')
  saved = null
  await renew()
  assert.equal(messages.at(-1).type,'expired')
})
