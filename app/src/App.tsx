import { useCallback, useEffect, useRef, useState } from 'react'
import { invoke, isTauri } from '@tauri-apps/api/core'
import { Button } from '@/components/ui/button'
import { Card, CardContent } from '@/components/ui/card'
import { Badge } from '@/components/ui/badge'
import { Switch } from '@/components/ui/switch'
import { ShieldCheck, Lock, Download, RefreshCw, Unlock, Eye, MousePointer2, Plus, Trash2, Pencil, Copy, Check, Globe, Zap, Link2, Settings2, Users, Sparkles, X, Timer, ChevronRight } from 'lucide-react'

type Agent={id:string;name:string;mode:string;approved:boolean;approvalMode:string;approvedUntil:string|null}
type State={version:string;agents:Agent[];controller:string|null;tunnel:{mode:string;url:string|null;stable:boolean;status:string;message:string|null;progress:number|null};tunnelChoice:string|null;firstRunDone:boolean;reduceAnimations:boolean;pending:{agentId:string;agentName:string;purpose:string;requested:string}|null;queue:string[];autoCheckUpdates:boolean;soundNotifications:boolean;telegramConfigured:boolean;updateStatus:{status:string;progress:number|null;message:string|null;version:string|null}}
const demo:State={version:'0.3.19',agents:[{id:'1',name:'Muse',mode:'guide',approved:false,approvalMode:'none',approvedUntil:null}],controller:null,tunnel:{mode:'none',url:null,stable:false,status:'idle',message:null,progress:null},tunnelChoice:null,firstRunDone:false,reduceAnimations:false,pending:null,queue:[],autoCheckUpdates:true,soundNotifications:true,telegramConfigured:false,updateStatus:{status:'idle',progress:null,message:null,version:null}}
// Tauri v2 injects __TAURI_INTERNALS__ into the desktop webview; a plain
// browser preview has neither that nor isTauri(). Only the preview is
// read-only — inside the desktop app, surface the real backend error
// instead of misreporting it as browser preview.
const inDesktopApp=()=>{ try{ return isTauri() }catch{ return '__TAURI_INTERNALS__' in window } }
const previewMsg='Open the desktop app to use this action (browser preview is read-only).'
const errText=(e:unknown)=>inDesktopApp()?`Action failed: ${e instanceof Error?e.message:String(e)}`:previewMsg
async function cmd<T>(name:string,args?:Record<string,unknown>):Promise<T>{
  if(!inDesktopApp()) throw new Error(previewMsg)
  return invoke<T>(name,args)
}
export default function App(){
  const [s,setS]=useState<State>(demo); const [live,setLive]=useState(false)
  const [tab,setTab]=useState<'home'|'guide'|'agents'|'tunnel'|'settings'>('home')
  const [code,setCode]=useState(''); const [copied,setCopied]=useState('')
  const [update,setUpdate]=useState<{version:string;url:string;page:string}|null>(null); const [updMsg,setUpdMsg]=useState(''); const updChecked=useRef(false)
  const [token,setToken]=useState(''); const [tgToken,setTgToken]=useState(''); const [tgChat,setTgChat]=useState(''); const [hostname,setHostname]=useState(''); const guided=useRef(false); const [msg,setMsg]=useState(''); const [toast,setToast]=useState(''); const [gen,setGen]=useState(false)
  const refresh=useCallback(async()=>{ try{ const st=await cmd<State>('get_state'); setS(st); setLive(true); return st }catch{ setLive(false); return null } },[])
  useEffect(()=>{ refresh(); const t=setInterval(refresh,1000); return ()=>clearInterval(t) },[refresh])
  // First start: guide page to choose Try (Quick) vs Long-term (Named).
  useEffect(()=>{ if(live&&!guided.current&&!s.firstRunDone&&s.tunnel.mode==='none'){ guided.current=true; setTab('guide') } },[live,s.firstRunDone,s.tunnel.mode])
  const act=async(fn:()=>Promise<unknown>,ok='Done')=>{ try{ await fn(); setMsg(ok); refresh() }catch(e){ setMsg(errText(e)) } }

  const showToast=(m:string,ms=2200)=>{setToast(m); setTimeout(()=>setToast(''),ms)}
  const copyText=async(text:string,label:string)=>{
    try{ await navigator.clipboard.writeText(text) }catch{
      const ta=document.createElement('textarea'); ta.value=text; document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove()
    }
    setCopied(label); showToast('Copied ✓ '+label); setTimeout(()=>setCopied(''),2200)
  }
  const genCode=useCallback(async()=>{ if(gen) return; setGen(true); showToast('Generating code…');
    try{ const c=await cmd<string>('pair_code'); setCode(c); showToast('Pairing code ready ✓') }
    catch(e){ showToast(inDesktopApp()?errText(e):'Open the desktop app to generate a code') } finally{ setGen(false) } },[gen])
  // Pre-generate as soon as Agents tab opens so copy is instant.
  useEffect(()=>{ if(tab==='agents'&&!code) genCode() },[tab]) // eslint-disable-line
  const baseUrl=s.tunnel.status==='connected'?s.tunnel.url:null
  const buildPrompt=(c:string,url:string)=>`Connect to my standby-cua computer-use MCP server.\n\n1. Pair first (code expires in 10 minutes, one-time):\n   POST ${url}/pair  with JSON {"code":"${c||'PAIRING_CODE'}","agent_name":"<your name>"}\n   Save the returned token. Never share it.\n2. Then add this MCP server (Streamable HTTP):\n   URL: ${url}/mcp\n   Header: X-CUA-Token: <token from step 1>\n3. Call session_status, then session_request with your purpose. I must approve on my PC (Guide = you point, I click; Control = you operate) before anything runs. You start locked.\n\nHow to control (read this) — work like a browser agent, not blind coordinates:
- Observe first: call session_status, then session_request (owner approves Guide = you point, they click; Control = you operate). You start locked. Then screenshot BEFORE any action and screen_info/window_list to know the layout. Never click from memory of a previous screen.
- Target elements, not pixels: prefer uia_tree to read the foreground window's element tree (name/type/bounds, like a DOM/accessibility tree) and uia_invoke by element name; use window_list/window_focus by title; wait_for_window/wait_for_text instead of fixed sleeps. Fall back to click coordinates only when no element matches, using the centre of the element bounds from uia_tree or the latest screenshot.
- Act one step at a time: click/type_text/key_press/hotkey/scroll/drag, input tools return a verification screenshot by default (return_screenshot=false to opt out) — check it before the next step. Cursor moves are smooth/interpolated and the orange AI cursor/frame + agent pill show the owner where you act; use visible cursor/keyboard, not shell, when the owner should see it. For live feedback poll screenshot about once a second passing if_hash=<last frame_hash> (unchanged frames return no image), or GET /stream?fps=5 MJPEG with your token header if your client can consume a stream. If the screen did not change as expected, re-observe (screenshot + uia_tree) and re-target; do not repeat the same blind click.
- Typing: click/focus the field first, screenshot to confirm focus, type_text, then verify the text landed before pressing Enter.
- Tools (40): session_status/session_request/session_revoke, screenshot/window_screenshot/screen_info/cursor_pos, mouse_move/click/drag/scroll/type_text/key_press/hotkey/wait, window_list/window_focus, uia_tree/uia_invoke, guide_show/guide_next/guide_close/guide_status, clipboard_get/clipboard_set, batch_actions, wait_for_text/wait_for_window, open_app, shell_run, file_list/file_read/file_write/file_delete, process_list/process_kill, admin_request/admin_approve_chat/admin_run. Call tools/list for exact schemas.
- Guide vs Control: Guide = guide_show highlights the target with an orange box + step card, the owner clicks, you advance with guide_next and poll guide_status. Control = you operate directly. Ask for the mode you need; the owner can switch/lock any time, or press Esc to pause you and take over (acting tools then return PAUSED — poll session_status and wait for the owner to click 'Hand back to AI').
- Approval: nothing runs until the owner approves on the PC (your name + purpose shown, default No; default 2h). Admin actions need separate one-time approval per exact target; dangerous shell commands need extra approval. Orange frame/cursor shows where you act and disappears when locked.
- Audit/revoke: every action is logged (text only, 30 days) under your agent name. Owner can lock/revoke instantly; call session_revoke when finished. If a call returns LOCKED, stop and ask the owner to approve again.`
  const agentPrompt=baseUrl?buildPrompt(code,baseUrl):''
  // Block placeholder prompts: auto-start the chosen tunnel first, wait for a real URL.
  const ensureTunnelUrl=async():Promise<string|null>=>{
    if(s.tunnel.url&&s.tunnel.status==='connected') return s.tunnel.url
    if(s.tunnel.status==='downloading'||s.tunnel.status==='starting'){ showToast('Tunnel is '+s.tunnel.status+'… wait for Connected ✓ on the Tunnel page',4500); setTab('tunnel'); return null }
    if(s.tunnel.status==='error'){ showToast('⚠ Tunnel not connected: '+(s.tunnel.message||'see Tunnel page'),6000); setTab('tunnel'); return null }
    const choice=s.tunnelChoice
    if(!choice){ showToast('⚠ Choose Try or Long-term tunnel first — prompt not copied',4500); setTab('guide'); return null }
    if(choice==='named'){ showToast('⚠ Long-term tunnel not ready: enter hostname + token — prompt not copied',4500); setTab('tunnel'); return null }
    if(choice!=='quick'){ showToast('⚠ No tunnel chosen yet — prompt not copied',4500); setTab('guide'); return null }
    showToast('Starting Quick Tunnel… watch the status on the Tunnel page',4000); setTab('tunnel')
    try{ await cmd('start_quick_tunnel') }catch(e){ showToast('⚠ Could not start Quick Tunnel: '+errText(e)+' — prompt not copied',6000); setTab('tunnel'); return null }
    for(let i=0;i<90;i++){ await new Promise(r=>setTimeout(r,1000)); const st=await refresh(); if(st?.tunnel.url&&st.tunnel.status==='connected') return st.tunnel.url; if(st?.tunnel.status==='error') break }
    showToast('⚠ Tunnel not connected yet — prompt not copied. See status on the Tunnel page.',5000); setTab('tunnel'); return null
  }
  const chooseTunnel=async(choice:'quick'|'named'|'skip')=>{
    try{ await cmd('set_tunnel_choice',{choice}) }catch(e){ showToast(inDesktopApp()?errText(e):'Open the desktop app to save your choice'); return }
    await refresh()
    if(choice==='quick'){ setTab('tunnel'); showToast('Starting Quick Tunnel…',3000); try{ await cmd('start_quick_tunnel') }catch(e){ showToast('⚠ Could not start Quick Tunnel: '+errText(e),6000) } }
    else if(choice==='named'){ setTab('tunnel') }
    else setTab('home')
  }
  const copyPrompt=async()=>{
    const url=await ensureTunnelUrl(); if(!url) return
    let c=code; if(!c){ setGen(true); showToast('Generating code…'); try{ c=await cmd<string>('pair_code'); setCode(c) }catch(e){ showToast(inDesktopApp()?errText(e):'Open the desktop app to generate a code'); setGen(false); return } setGen(false) }
    await copyText(buildPrompt(c,url),'prompt (code + URL + instructions)')
  }
  const copyMcpConfig=async()=>{ const url=await ensureTunnelUrl(); if(!url) return; await copyText(JSON.stringify({mcpServers:{'standby-cua':{url:url+'/mcp',headers:{'X-CUA-Token':'<token returned by POST /pair>'}}}},null,2),'MCP config') }
  const copyMcpUrl=async()=>{ const url=await ensureTunnelUrl(); if(!url) return; await copyText(url+'/mcp','MCP URL') }

  // Auto check update on startup (GitHub releases). Q20: notify in GUI,
  // one click downloads + installs directly in-app (no manual download).
  const checkUpdate=useCallback(async(manual=false)=>{
    if(manual) setUpdMsg('Checking…')
    try{
      const r=await fetch('https://api.github.com/repos/lkfsul36-coder/standby-cua/releases/latest',{headers:{Accept:'application/vnd.github+json'}})
      if(!r.ok) throw new Error('GitHub '+r.status)
      const j=await r.json(); const latest=String(j.tag_name||'').replace(/^v/,'')
      const cur=s.version; const parts=(v:string)=>v.split('.').map(n=>parseInt(n)||0)
      const [a,b]=[parts(latest),parts(cur)]; let newer=false
      for(let i=0;i<3;i++){ if((a[i]||0)>(b[i]||0)){newer=true;break} if((a[i]||0)<(b[i]||0)) break }
      if(newer){
        const assets=(j.assets||[]) as {name:string;browser_download_url:string}[]
        const pick=assets.find(x=>/_x64-setup\.exe$/.test(x.name))||assets.find(x=>/setup\.exe$/.test(x.name))||assets.find(x=>/\.msi$/.test(x.name))
        setUpdate({version:latest,url:pick?.browser_download_url||j.html_url,page:j.html_url})
        setUpdMsg('Update v'+latest+' available')
      } else { setUpdate(null); setUpdMsg('Up to date (v'+cur+')') }
    }catch(e){ if(manual) setUpdMsg('Update check failed: '+(e instanceof Error?e.message:String(e))) }
  },[s.version])
  useEffect(()=>{ if(live&&s.autoCheckUpdates&&!updChecked.current){ updChecked.current=true; checkUpdate() } },[live,s.autoCheckUpdates,checkUpdate])
  const updBusy=s.updateStatus.status==='downloading'||s.updateStatus.status==='installing'
  const openUpdate=async()=>{ if(!update||updBusy) return
    // One click: download + install directly in-app, app reopens itself.
    try{ showToast('Downloading update…',4000); await cmd('install_update',{url:update.url,version:update.version}) }
    catch(e){ showToast('⚠ Update failed: '+errText(e),6000) } }
  const tunnelBusy=s.tunnel.status==='downloading'||s.tunnel.status==='starting'
  const controlling=s.agents.find(a=>a.id===s.controller)
  const approved=s.agents.filter(a=>a.approved)
  return <div className={`min-h-screen ${s.reduceAnimations?'no-anim':''}`}>
    <header className="mx-auto flex max-w-3xl items-center justify-between px-6 pt-7">
      <div className="flex items-center gap-3">
        <div className="grid h-11 w-11 place-items-center rounded-2xl bg-zinc-900 border border-zinc-800 text-xl">⏻</div>
        <div><div className="font-bold tracking-tight">standby-cua</div><div className="text-xs text-zinc-500">AI points, you approve · v{s.version}</div></div>
      </div>
      <Badge tone={controlling?'orange':approved.length?'green':'zinc'}>{controlling?'Controlling':approved.length?'Approved':'Locked'}</Badge>
    </header>

    <main className="mx-auto max-w-3xl px-6 pb-28 pt-8 space-y-5">
      {update&&<Card className="border-orange-500/60"><CardContent className="flex flex-wrap items-center justify-between gap-3">
        <div><div className="font-bold">Update available: v{update.version}</div>
        <p className="text-xs text-zinc-500 mt-1">You are on v{s.version}. One click updates right here — no manual download. The app closes and reopens itself.</p>
        {(updBusy||s.updateStatus.status==='error')&&<div className="mt-3 min-w-64">
          {updBusy&&<div className="h-3 overflow-hidden rounded-full bg-zinc-800"><div className="h-full rounded-full bg-orange-400 transition-all duration-300" style={{width:(s.updateStatus.progress??0)+'%'}}/></div>}
          <div className={`mt-1.5 text-xs font-bold ${s.updateStatus.status==='error'?'text-red-400':'text-orange-300'}`}>{s.updateStatus.message}</div>
        </div>}</div>
        <div className="flex gap-2"><Button disabled={updBusy} onClick={openUpdate}><Download size={16}/> {s.updateStatus.status==='downloading'?`Downloading ${s.updateStatus.progress??0}%`:s.updateStatus.status==='installing'?'Installing…':s.updateStatus.status==='error'?'Retry update':'Update now'}</Button>
        {!updBusy&&<Button variant="ghost" onClick={()=>setUpdate(null)}>Later</Button>}</div>
      </CardContent></Card>}
      {tab==='home'&&<>
        <section className="text-center py-6 slideup">
          <div className={`mx-auto grid h-28 w-28 place-items-center rounded-full border ${controlling?'border-orange-500/60 bg-orange-500/10 pulse-ring':'border-zinc-800 bg-zinc-900'}`}>
            {controlling?<MousePointer2 className="h-11 w-11 text-orange-400"/>:<Lock className="h-11 w-11 text-zinc-300"/>}
          </div>
          <h1 className="mt-6 text-4xl font-extrabold tracking-tight">{controlling?`${controlling.name} is controlling`:'Locked & standing by'}</h1>
          <p className="mx-auto mt-2 max-w-md text-sm leading-6 text-zinc-400">Agents can connect any time, but nothing runs until you approve on this screen. Guide mode: AI points, you click.</p>
          {approved.length>0&&<Button className="mt-5" variant="secondary" onClick={()=>act(()=>cmd('lock_all'),'Locked')}><Lock size={16}/> Lock all now</Button>}
        </section>

        <div className="grid gap-3 sm:grid-cols-3">
          {[
            {n:1,t:'Add agent',d:'Copy a prompt for your agent',icon:Plus,go:()=>setTab('agents')},
            {n:2,t:'Tunnel',d:s.tunnel.status==='connected'?'Connected ✓ '+(s.tunnel.url??''):s.tunnel.mode==='none'?'Quick or Named tunnel':(s.tunnel.message??s.tunnel.status),icon:Globe,go:()=>setTab('tunnel')},
            {n:3,t:'Approve',d:'Guide or Control, you choose',icon:ShieldCheck,go:()=>setTab('agents')},
          ].map(x=><button key={x.n} onClick={x.go} className="text-left"><Card className="h-full transition hover:border-orange-500/50 hover:-translate-y-0.5"><CardContent>
            <div className="flex items-center justify-between"><span className="grid h-9 w-9 place-items-center rounded-full bg-orange-500/15 text-orange-400 font-bold">{x.n}</span><ChevronRight className="text-zinc-600" size={18}/></div>
            <div className="mt-4 font-bold flex items-center gap-2"><x.icon size={16}/>{x.t}</div>
            <p className="mt-1 text-xs leading-5 text-zinc-500 break-all">{x.d}</p>
          </CardContent></Card></button>)}
        </div>

        <Card><CardContent className="flex items-center justify-between gap-4">
          <div><div className="font-semibold">Tunnel</div><div className="text-xs mt-1">{s.tunnel.mode==='none'?<span className="text-zinc-500">Not set up yet — Quick Tunnel needs no account.</span>:<TunnelStatusLine t={s.tunnel}/>}</div></div>
          <Button variant="secondary" size="sm" onClick={()=>setTab('tunnel')}>Set up</Button>
        </CardContent></Card>
      </>}

      {tab==='guide'&&<>
        <section className="text-center py-4 slideup">
          <h1 className="text-3xl font-extrabold tracking-tight">How will your agent reach this PC?</h1>
          <p className="mx-auto mt-2 max-w-md text-sm leading-6 text-zinc-400">First start guide — choose one. We mark it down and auto-start it before Copy prompt. You can change later in Tunnel. Locked by default either way.</p>
        </section>
        <div className="grid gap-4 sm:grid-cols-2">
          <Card className="border-orange-500/50"><CardContent>
            <Zap className="text-orange-400"/><h3 className="mt-3 text-lg font-bold">Try it — Quick Tunnel</h3>
            <p className="mt-1 text-xs leading-5 text-zinc-500">No account, no domain. Instant temporary URL, changes on restart. Best to test now.</p>
            <Button className="mt-4 w-full" onClick={()=>chooseTunnel('quick')}>Try it now</Button>
          </CardContent></Card>
          <Card><CardContent>
            <Link2 className="text-sky-400"/><h3 className="mt-3 text-lg font-bold">Long-term — Named Tunnel</h3>
            <p className="mt-1 text-xs leading-5 text-zinc-500">Stable URL on your own domain (free cc.cd / dpdns.org work) + Cloudflare Access. Best for everyday use.</p>
            <Button variant="secondary" className="mt-4 w-full" onClick={()=>chooseTunnel('named')}>Set up long-term</Button>
          </CardContent></Card>
        </div>
        <Card><CardContent><h3 className="font-bold">📱 Phone approval (optional): Telegram</h3><p className="mt-1 text-xs leading-5 text-zinc-500">Use your own Telegram bot: create one with @BotFather, message it once, then paste bot token + your chat ID in Settings → Telegram approval. New agents then send Approve Guide / Control / Deny buttons to your phone. Only your chat ID can approve. Full tutorial: docs/TELEGRAM.md on GitHub.</p><Button variant="secondary" size="sm" className="mt-3" onClick={()=>setTab('settings')}>Set up Telegram</Button></CardContent></Card>
        <p className="text-center"><button className="text-xs text-zinc-500 underline" onClick={()=>chooseTunnel('skip')}>Skip for now (agent on this PC only)</button></p>
      </>}

      {tab==='agents'&&<>
        <h2 className="text-2xl font-bold flex items-center gap-2"><Users/> Agents</h2>
        <Card><CardContent>
          <div className="flex flex-wrap items-center justify-between gap-4">
            <div><div className="font-semibold">Pair a new agent</div><p className="text-xs text-zinc-500 mt-1">Copy prompt includes the code, tunnel URL and connection instructions · 10 minutes · one-time</p></div>
            <div className="flex gap-2"><Button disabled={gen} onClick={copyPrompt}><Copy size={16}/> {gen?'Generating…':'Copy prompt'}</Button><Button disabled={gen} variant="secondary" onClick={genCode}><Plus size={16}/> New code</Button></div>
          </div>
          {gen&&!code&&<div className="mt-5 rounded-2xl bg-zinc-950 border border-zinc-800 py-5 text-center text-sm text-zinc-400 animate-pulse">Generating pairing code…</div>}
          {code&&<div className="mt-5 flex items-center justify-center gap-3 rounded-2xl bg-zinc-950 border border-zinc-800 py-5">
            <span className="text-4xl font-extrabold tracking-[.3em]">{code}</span>
            <Button size="sm" variant="secondary" onClick={()=>copyText(code,'pairing code')}>{copied==='pairing code'?<Check size={14} className="text-emerald-400"/>:<Copy size={14}/>} Copy code</Button>
          </div>}
          <div className="mt-5 rounded-2xl border border-zinc-800 bg-zinc-950/60 p-4">
            <div className="font-semibold text-sm">Your agent doesn't know this app yet — paste this to it</div>
            <p className="text-xs text-zinc-500 mt-1">Works for Claude, Cursor, ChatGPT/Codex, Gemini CLI and other MCP agents. {s.tunnel.status==='connected'?'Tunnel connected ✓ URL is filled in.':'Start a tunnel and wait for Connected ✓ so the URL is filled in automatically.'}</p>
            <div className="mt-3 flex flex-wrap gap-2">
              <Button size="sm" variant="secondary" onClick={copyPrompt}><Copy size={14}/> Copy prompt</Button>
              <Button size="sm" variant="secondary" onClick={copyMcpConfig}><Copy size={14}/> Copy MCP config (Claude/Cursor)</Button>
              <Button size="sm" variant="ghost" onClick={copyMcpUrl}><Link2 size={14}/> Copy MCP URL</Button>
            </div>
            {baseUrl?<pre className="mt-3 max-h-36 overflow-auto whitespace-pre-wrap rounded-xl bg-zinc-900 p-3 text-[11px] leading-5 text-zinc-400">{agentPrompt}</pre>:<div className="mt-3 rounded-xl border border-amber-500/40 bg-amber-500/10 p-3 text-xs leading-5 text-amber-300">⚠ Tunnel not connected yet. Copy prompt is blocked until Connected ✓ — it will auto-start your chosen tunnel first. <button className="underline font-bold" onClick={()=>setTab(s.tunnelChoice?'tunnel':'guide')}>{s.tunnelChoice?'Open tunnel setup':'Choose Try or Long-term'}</button></div>}
          </div>
        </CardContent></Card>
        {s.agents.length===0&&<p className="text-center text-sm text-zinc-500 py-8">No agents paired yet.</p>}
        {s.agents.map(a=><Card key={a.id}><CardContent className="flex flex-wrap items-center gap-4">
          <div className={`grid h-12 w-12 place-items-center rounded-full border-2 font-bold ${a.approved?(a.mode==='guide'?'border-sky-400 text-sky-300':'border-orange-500 text-orange-300'):'border-zinc-700 text-zinc-500'}`}>{a.name.slice(0,1).toUpperCase()}</div>
          <div className="min-w-36 flex-1"><div className="font-bold">{a.name}</div><div className="mt-1 flex gap-2"><Badge tone={a.mode==='guide'?'blue':'orange'}>{a.mode}</Badge><Badge tone={a.approved?'green':'zinc'}>{a.approved?'approved':'locked'}</Badge></div></div>
          <div className="flex gap-2">
            <Button size="sm" variant="secondary" onClick={()=>act(()=>cmd('set_mode',{id:a.id,mode:a.mode==='guide'?'control':'guide'}))}>{a.mode==='guide'?<><MousePointer2 size={14}/> Control</>:<><Eye size={14}/> Guide</>}</Button>
            <Button size="sm" variant="ghost" aria-label="Rename" onClick={()=>{const n=prompt('Agent name',a.name); if(n) act(()=>cmd('rename_agent',{id:a.id,name:n}))}}><Pencil size={15}/></Button>
            {a.approved&&<Button size="sm" variant="secondary" onClick={()=>act(()=>cmd('revoke_agent',{id:a.id}),'Locked')}><Lock size={14}/> Lock</Button>}
            <Button size="sm" variant="ghost" aria-label="Remove" onClick={()=>{if(confirm(`Remove ${a.name}?`)) act(()=>cmd('remove_agent',{id:a.id}),'Removed')}}><Trash2 size={15} className="text-red-400"/></Button>
          </div>
        </CardContent></Card>)}
      </>}

      {tab==='tunnel'&&<>
        <h2 className="text-2xl font-bold flex items-center gap-2"><Globe/> Tunnel</h2>
        <p className="text-sm text-zinc-400">No public IP needed. Your agent reaches this PC through an outbound tunnel.</p>
        <TunnelStatusCard t={s.tunnel} copyUrl={u=>copyText(u,'tunnel URL')}/>
        <div className="grid gap-4 sm:grid-cols-2">
          <Card className="border-orange-500/40"><CardContent>
            <Zap className="text-orange-400"/><h3 className="mt-3 font-bold">Quick Tunnel</h3>
            <p className="mt-1 text-xs leading-5 text-zinc-500">Try it now. No Cloudflare account, instant temporary URL. URL changes on restart.</p>
            <Button className="mt-4 w-full" disabled={tunnelBusy} onClick={()=>chooseTunnel('quick')}>{tunnelBusy?'Working… see status above':'Start Quick Tunnel'}</Button>
          </CardContent></Card>
          <Card><CardContent>
            <Link2 className="text-sky-400"/><h3 className="mt-3 font-bold">Named Tunnel + Access</h3>
            <p className="mt-1 text-xs leading-5 text-zinc-500">Stable URL for everyday use. Needs your domain on Cloudflare (free cc.cd / dpdns.org work).</p>
            <input value={hostname} onChange={e=>setHostname(e.target.value)} placeholder="Hostname e.g. cua.your-domain.com" className="mt-4 w-full rounded-full border border-zinc-700 bg-zinc-950 px-4 py-2.5 text-sm outline-none focus:border-orange-500"/>
            <input type="password" value={token} onChange={e=>setToken(e.target.value)} placeholder="Paste tunnel token (stored only here)" className="mt-3 w-full rounded-full border border-zinc-700 bg-zinc-950 px-4 py-2.5 text-sm outline-none focus:border-orange-500"/>
            <Button variant="secondary" className="mt-3 w-full" disabled={tunnelBusy} onClick={()=>{showToast('Starting Named Tunnel…',3000);act(async()=>{await cmd('set_tunnel_choice',{choice:'named'});await cmd('save_named_tunnel',{token,hostname})},'Starting — watch the status above until Connected ✓')}}>{tunnelBusy?'Working… see status above':'Save + start'}</Button>
          </CardContent></Card>
        </div>
        <ol className="space-y-2 text-sm text-zinc-400">
          {['Cloudflare → Zero Trust → Networks → Tunnels → Create tunnel','Copy only the tunnel token, paste it above','Public Hostname: cua.your-domain.com → http://127.0.0.1:18766','Access app + service token for your agent'].map((t,i)=><li key={i} className="flex gap-3"><span className="grid h-6 w-6 shrink-0 place-items-center rounded-full bg-zinc-800 text-xs font-bold">{i+1}</span>{t}</li>)}
        </ol>
      </>}

      {tab==='settings'&&<>
        <h2 className="text-2xl font-bold flex items-center gap-2"><Settings2/> Settings</h2>
        <Card><CardContent className="space-y-5">
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Reduce animations</div><p className="text-xs text-zinc-500 mt-1">Calmer popups and transitions.</p></div>
            <Switch checked={s.reduceAnimations} onCheckedChange={v=>{setS({...s,reduceAnimations:v});act(()=>cmd('set_reduce_animations',{on:v}))}}/></div>
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Auto check for updates</div><p className="text-xs text-zinc-500 mt-1">On startup, check GitHub releases and notify here. Updating is one click in-app — downloads and installs directly, no manual download.</p></div>
            <Switch checked={s.autoCheckUpdates} onCheckedChange={v=>{setS({...s,autoCheckUpdates:v});act(()=>cmd('set_auto_check_updates',{on:v}))}}/></div>
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Sound notifications</div><p className="text-xs text-zinc-500 mt-1">Sound + window pops to front when an agent asks for approval; sound when tunnel connects or fails. Tray icon colour shows status.</p></div>
            <Switch checked={s.soundNotifications} onCheckedChange={v=>{setS({...s,soundNotifications:v});act(()=>cmd('set_sound_notifications',{on:v}))}}/></div>
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Updates</div><p className="text-xs text-zinc-500 mt-1">{updMsg||('Current version v'+s.version)}</p></div>
            {update?<Button size="sm" disabled={updBusy} onClick={openUpdate}><Download size={14}/> {updBusy?(s.updateStatus.message??'Updating…'):'Update to v'+update.version}</Button>:<Button size="sm" variant="secondary" onClick={()=>checkUpdate(true)}><RefreshCw size={14}/> Check now</Button>}</div>
          <div><div className="font-semibold">Telegram phone approval {s.telegramConfigured?'✓ configured':''}</div><p className="text-xs text-zinc-500 mt-1">Your own bot (@BotFather). Token stays on this PC only, never shown again. Only your chat ID can approve Guide/Control/Deny.</p>
            <div className="mt-2 flex flex-wrap gap-2"><input type="password" value={tgToken} onChange={e=>setTgToken(e.target.value)} placeholder="Bot token" className="rounded-xl bg-zinc-950 border border-zinc-800 px-3 py-2 text-sm"/><input value={tgChat} onChange={e=>setTgChat(e.target.value)} placeholder="Chat ID" className="rounded-xl bg-zinc-950 border border-zinc-800 px-3 py-2 text-sm"/>
            <Button size="sm" onClick={()=>act(()=>cmd('set_telegram',{botToken:tgToken,chatId:tgChat}),'Telegram saved — restart app to start polling')}>Save</Button>
            {s.telegramConfigured&&<Button size="sm" variant="ghost" onClick={()=>act(()=>cmd('set_telegram',{botToken:'',chatId:''}),'Telegram removed')}>Remove</Button>}</div></div>
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Audit log</div><p className="text-xs text-zinc-500 mt-1">Text actions only, kept 30 days.</p></div>
            <Button size="sm" variant="secondary" onClick={()=>act(()=>cmd('open_audit_log'))}>Open</Button></div>
          <div className="flex items-center justify-between gap-4"><div><div className="font-semibold">Lock everything</div><p className="text-xs text-zinc-500 mt-1">Revoke all approvals immediately.</p></div>
            <Button size="sm" variant="secondary" onClick={()=>act(()=>cmd('lock_all'),'Locked')}><Lock size={14}/> Lock all</Button></div>
        </CardContent></Card>
        <p className="text-xs text-zinc-600">Free code signing provided by SignPath.io, certificate by SignPath Foundation (application in progress). Beta.</p>
      </>}
      {msg&&<p className="text-center text-xs text-zinc-500">{msg}{live?'':' · preview data'}</p>}
    </main>

    {toast&&<div className="fixed bottom-24 left-1/2 z-50 -translate-x-1/2 rounded-full bg-emerald-500 px-5 py-2.5 text-sm font-bold text-white shadow-2xl slideup">{toast}</div>}
    <nav className="fixed bottom-5 left-1/2 flex -translate-x-1/2 gap-1 rounded-full border border-zinc-800 bg-zinc-900/90 p-1.5 shadow-2xl backdrop-blur">
      {([['home',Sparkles,'Home'],['agents',Users,'Agents'],['tunnel',Globe,'Tunnel'],['settings',Settings2,'Settings']] as const).map(([k,Icon,label])=>
        <button key={k} onClick={()=>setTab(k)} className={`flex items-center gap-2 rounded-full px-4 py-2.5 text-sm font-semibold transition ${tab===k?'bg-orange-500 text-white':'text-zinc-400 hover:text-white'}`}><Icon size={16}/><span className="hidden sm:inline">{label}</span></button>)}
    </nav>

    {s.pending&&<ApprovalInvite pending={s.pending} reduce={s.reduceAnimations} done={()=>{setMsg('');refresh()}}/>}
  </div>
}


type TunnelState=State['tunnel']
function TunnelStatusLine({t}:{t:TunnelState}){
  if(t.status==='connected') return <span className="font-bold text-emerald-400">● Connected ✓ <span className="font-mono font-normal break-all">{t.url}</span></span>
  if(t.status==='downloading') return <span className="font-bold text-sky-400">● Downloading cloudflared… {t.progress??0}%</span>
  if(t.status==='starting') return <span className="font-bold text-amber-400">● Starting… waiting for Cloudflare to register</span>
  if(t.status==='error') return <span className="font-bold text-red-400">● Not connected — {t.message}</span>
  if(t.status==='unknown') return <span className="font-bold text-amber-400">● Status unknown — restart the tunnel to verify</span>
  return <span className="text-zinc-500">Not connected</span>
}
function TunnelStatusCard({t,copyUrl}:{t:TunnelState;copyUrl:(u:string)=>void}){
  const tone=t.status==='connected'?'border-emerald-500/60 bg-emerald-500/10'
    :t.status==='error'?'border-red-500/60 bg-red-500/10'
    :t.status==='downloading'?'border-sky-500/60 bg-sky-500/10'
    :(t.status==='starting'||t.status==='unknown')?'border-amber-500/60 bg-amber-500/10':'border-zinc-800'
  const title=t.status==='connected'?'Connected ✓'
    :t.status==='downloading'?'Downloading cloudflared…'
    :t.status==='starting'?'Starting tunnel…'
    :t.status==='error'?'Not connected'
    :t.status==='unknown'?'Status unknown':'No tunnel yet'
  return <Card className={tone}><CardContent>
    <div className="flex flex-wrap items-center justify-between gap-3">
      <div className="min-w-0">
        <div className="text-lg font-extrabold">{title}{t.mode!=='none'&&<span className="ml-2 text-xs font-semibold text-zinc-400">{t.mode==='named'?'Named Tunnel':'Quick Tunnel'}</span>}</div>
        <p className="mt-1 text-sm text-zinc-300">{t.message||(t.status==='idle'?'Start Quick Tunnel, or save a Named Tunnel below.':'')}</p>
        {t.url&&<div className="mt-1 truncate font-mono text-sm">{t.url} <span className="font-sans text-xs text-zinc-500">{t.stable?'· stable':'· may change on restart'}</span></div>}
      </div>
      {t.status==='connected'&&t.url&&<Button size="sm" variant="secondary" onClick={()=>copyUrl(t.url!)}><Copy size={14}/> Copy URL</Button>}
    </div>
    {t.status==='downloading'&&<div className="mt-4">
      <div className="h-3 overflow-hidden rounded-full bg-zinc-800">
        <div className="h-full rounded-full bg-sky-400 transition-all duration-300" style={{width:(t.progress??0)+'%'}}/>
      </div>
      <div className="mt-1.5 text-xs font-bold text-sky-300">{t.progress??0}% — one-time download, only shown while downloading</div>
    </div>}
    {t.status==='starting'&&<div className="mt-4 h-3 overflow-hidden rounded-full bg-zinc-800"><div className="h-full w-1/3 animate-pulse rounded-full bg-amber-400"/></div>}
  </CardContent></Card>
}

function ApprovalInvite({pending,reduce,done}:{pending:NonNullable<State['pending']>;reduce:boolean;done:()=>void}){
  const [mode,setMode]=useState<'guide'|'control'>('guide')
  const [mins,setMins]=useState(120); const [left,setLeft]=useState(90)
  const sent=useRef(false)
  const decide=useCallback(async(accept:boolean)=>{
    if(sent.current) return; sent.current=true
    try{ await cmd('decide_approval',{id:pending.agentId,accept,mode,minutes:mins}) }catch{}
    done()
  },[pending.agentId,mode,mins,done])
  useEffect(()=>{ const t=setInterval(()=>setLeft(v=>{ if(v<=1){clearInterval(t);decide(false);return 0} return v-1 }),1000); return ()=>clearInterval(t) },[decide])
  return <div className="fixed inset-0 z-50 grid place-items-center bg-black/70 p-4 backdrop-blur-sm" role="alertdialog" aria-label="Approval request">
    <div className={`w-[min(92vw,420px)] rounded-[28px] border-2 border-orange-500/70 bg-zinc-900 p-6 shadow-2xl ${reduce?'':'slideup'}`}>
      <div className="flex items-start gap-3">
        <div className={`grid h-12 w-12 shrink-0 place-items-center rounded-full border-2 font-bold ${mode==='guide'?'border-sky-400 text-sky-300':'border-orange-500 text-orange-300'}`}>{pending.agentName.slice(0,1).toUpperCase()}</div>
        <div className="min-w-0 flex-1">
          <div className="text-lg font-extrabold">🔔 {pending.agentName} wants in</div>
          <p className="mt-0.5 text-sm text-zinc-400">{pending.purpose||'Control this desktop'}</p>
        </div>
        <div className="relative grid h-10 w-10 place-items-center text-[11px] font-bold text-zinc-400">
          <svg className="absolute inset-0 -rotate-90" viewBox="0 0 40 40"><circle cx="20" cy="20" r="17" fill="none" stroke="#27272a" strokeWidth="3"/><circle cx="20" cy="20" r="17" fill="none" stroke="#f97316" strokeWidth="3" strokeDasharray={107} strokeDashoffset={107*(1-left/90)} strokeLinecap="round"/></svg>{left}
        </div>
      </div>
      <div className="mt-4 grid grid-cols-2 gap-1 rounded-full bg-zinc-950 p-1">
        {([['guide',Eye,'Guide · AI points'],['control',MousePointer2,'Control']] as const).map(([m,Icon,l])=>
          <button key={m} onClick={()=>setMode(m)} className={`flex items-center justify-center gap-1.5 rounded-full py-2 text-xs font-bold transition ${mode===m?'bg-zinc-800 text-white':'text-zinc-500'}`}><Icon size={14}/>{l}</button>)}
      </div>
      <div className="mt-2 flex gap-1.5">
        {[[30,'30m'],[120,'2h'],[480,'8h'],[0,'Forever']].map(([v,l])=>
          <button key={l} onClick={()=>setMins(v as number)} className={`flex-1 rounded-full py-2 text-xs font-bold transition ${mins===v?'bg-orange-500/20 text-orange-300 border border-orange-500/50':'bg-zinc-950 text-zinc-500 border border-transparent'}`}>{l}</button>)}
      </div>
      <div className="mt-4 flex gap-2">
        <Button variant="secondary" className="flex-1" autoFocus onClick={()=>decide(false)}><X size={16}/> Decline</Button>
        <Button className="flex-1" onClick={()=>decide(true)}><Unlock size={16}/> Accept</Button>
      </div>
      <p className="mt-3 flex items-center justify-center gap-1 text-[11px] text-zinc-600"><Timer size={12}/> No answer in {left}s = Decline</p>
    </div>
  </div>
}
