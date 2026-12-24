'use strict'
const fs=require('fs'),http=require('http'),net=require('net'),cp=require('child_process'),path=require('path')
const token=()=>require('crypto').randomBytes(24).toString('hex'),key=token(),host='127.0.0.1',wait=n=>new Promise(r=>setTimeout(r,n)),target='https://www.gstatic.com/generate_204'
const vault=require('./vault.cjs'),{receive}=require('./profiles.cjs'),{measure}=require('./speed.cjs')
const connection=require('./connection.cjs'),batch=require('./batch.cjs')
const desktop=require('./desktop.cjs'),quality=require('./quality.cjs')
let samplesByNode={}
const tray=process.argv.includes('--tray')
let rules=[],updated=0,remember=false,speeds={},favorites=[],job,quitting,shutdown,stopping,refreshHours=0,nextRefresh=0,activeProfile='临时导入',profileId='',profiles=[],skipped=0,truncated=0,verified=0,closingAt=0,restoring=false
const home=path.join(process.env.LOCALAPPDATA,'XiaoFuVPN'),exe=path.join(__dirname,'mihomo.exe')
fs.mkdirSync(home,{recursive:true})
let report='',phase='',nodes=[],source='',usage={},selected=0,mode='rule',kind='system',run,busy=false,last=Date.now(),origin,logs=[],delays={}
const health=require('./health.cjs'),traffic=require('./traffic.cjs')
let lastRanking=0,windowClosedAt=0,economy=true,bypass=[]
const updates=require('./updates.cjs').create(home)
const results=new Map()
function log(s){logs.unshift(new Date().toLocaleTimeString()+'  '+s);logs.length=Math.min(12,logs.length)}
function fail(s){throw Object.assign(Error(s),{safe:true})}

function initData(){
 for(const f of ['geoip.dat','geosite.dat']){
  const src=path.join(__dirname,f),dst=path.join(home,f)
  if(!fs.existsSync(dst)||fs.statSync(src).size!==fs.statSync(dst).size)fs.copyFileSync(src,dst)
 }
}
initData()
function choiceFor(i){return i===-1?'Auto':i===-2?'Fallback':'XF'+i}
function label(i){return i===-1?'自动选择':i===-2?'故障转移':nodes[i]?.label}
function assertActive(){if(quitting||job?.signal.aborted)fail('操作已取消')}
function profileKey(s){return require('crypto').createHash('sha256').update(String(s||'')).digest('hex').slice(0,20)}
function profileName(s){
 if(!s.startsWith('https://'))return '本地节点'
 const u=new URL(s)
 if(u.origin==='https://tv1x1ezy.pages.dev'&&u.pathname.startsWith('/sub/'))return 'CFPilot'
 if(u.origin==='https://123.xiaofubaobao.ccwu.cc'&&/^\/sub\/?$/.test(u.pathname))return 'edgetunnel'
 const domain=u.hostname.replace(/^www\./i,'')
 if(net.isIP(domain)||domain.startsWith('[')||domain.split('.').some(x=>x.length>24))return '在线订阅'
 return domain
}
function currentRecord(){
 return {economy,bypass,id:profileId,name:activeProfile,nodes,usage,source,rules,updated,selected,mode,kind,favorites,refreshHours,skipped,truncated,remember}
}
function schedule(){nextRefresh=remember&&source.startsWith('https://')&&refreshHours?Date.now()+3600000*refreshHours:0}
function useProfile(p={}){
 lastRanking=0
 if(profileId&&profileId!==p.id&&profiles.some(item=>item.id===profileId)){
  results.set(profileId,{delays,speeds,samplesByNode})
 }
 nodes=p.nodes||[];usage=p.usage||{};source=p.source||'';rules=p.rules||[];updated=p.updated||0
 skipped=p.skipped||0;truncated=p.truncated||0;profileId=p.id||'';activeProfile=p.name||'我的订阅'
 economy=p.economy!==false;bypass=traffic.cleanList(p.bypass)
 remember=!!p.remember;selected=p.selected??0;mode=p.mode||'rule';kind=p.kind||'system'
 favorites=p.favorites||[];refreshHours=p.refreshHours||0
 const prior=results.get(profileId)
 samplesByNode=prior?.samplesByNode||{};report='';delays=prior?.delays||{};speeds=prior?.speeds||{};verified=0;schedule()
 results.delete(profileId)
 if(nextRefresh&&updated+refreshHours*3600000<Date.now())nextRefresh=Date.now()+3000
}
function upsert(record){
 return profiles.some(p=>p.id===record.id)?profiles.map(p=>p.id===record.id?record:p):[...profiles,record]
}
// Commit saved profiles first. A failed Windows write must leave the old subscription active.
async function saveRecords(records,active){
 const saved=records.filter(p=>p.remember)
 try{
  if(saved.length)await vault.save({version:2,current:saved.find(p=>p.id===active)?.id||saved[0].id,profiles:saved})
  else if(profiles.some(p=>p.remember))vault.forget()
 }catch{fail('Windows 加密存储更新失败，已保留原存档。')}
}
async function persist(){
 if(!profileId)return
 const next=upsert(currentRecord())
 if(remember)await saveRecords(next,profileId)
 profiles=next
}
async function restore(){
 if(!vault.exists())return
 try{
  const data=await vault.read()
  const saved=Array.isArray(data?.profiles)?data.profiles:[data]
  const restored=saved.filter(p=>p?.nodes?.length&&p.source&&p.remember!==false).map(p=>({
   ...p,id:p.id||profileKey(p.source),name:profileName(p.source),remember:true
  }))
  if(!restored.length)throw Error()
  profiles=restored
  useProfile(profiles.find(p=>p.id===data.current)||profiles[0])
  log('已从 Windows 加密存储恢复 '+profiles.length+' 份订阅')
 }catch{log('已保存的订阅无法读取，请重新导入。')}
}
async function load(s,save=remember){
 const p=await receive(s,job?.signal)
 assertActive()
 const id=profileKey(p.source),previous=profiles.find(x=>x.id===id)
 const selectedBefore=previous?.selected??0
 const previousLabel=previous?.nodes[selectedBefore]?.label
 const idx=selectedBefore<0?selectedBefore:Math.max(0,p.nodes.findIndex(x=>x.label===previousLabel))
 const cfg=config({},'local','rule',0,p.nodes,p.rules)
 delete cfg['external-controller'];delete cfg.secret;delete cfg['mixed-port']
 await new Promise((ok,no)=>{
  const c=cp.execFile(exe,['-d',home,'-t','-f','-'],{windowsHide:true,timeout:16000,signal:job?.signal},err=>err?no(Object.assign(Error('订阅未通过内核校验，已保留上次线路。'),{safe:true})):ok())
  c.stdin.on('error',()=>{});c.stdin.end(JSON.stringify(cfg))
 })
 assertActive()
 const fav=(previous?.favorites||[]).filter(x=>p.nodes.some(n=>n.label===x))
 const keep=save||!!previous?.remember
 const next={...p,economy:previous?.economy!==false,bypass:traffic.cleanList(previous?.bypass),id,name:profileName(p.source),selected:idx,mode:previous?.mode||mode,kind:previous?.kind||kind,
  favorites:fav,refreshHours:keep?previous?.refreshHours||0:0,remember:keep}
 const records=upsert(next)
 if(keep)await saveRecords(records,id)
 results.delete(id)
 profiles=records;useProfile(next)
 log(activeProfile+' 已导入 '+nodes.length+' 条线路'+(skipped?' · 已跳过 '+skipped+' 条':'')+(truncated?' · 超过上限 '+truncated+' 条':''))
}
function port(){return new Promise((ok,no)=>{let s=net.createServer().on('error',no).listen(0,host,()=>{let p=s.address().port;s.close(()=>ok(p))})})}
function config(r,k,m,i,items=nodes,profileRules=rules){
 let names=items.map(x=>x.n.name),choice=i===-1?'Auto':i===-2?'Fallback':names[i]
 let localRules=['IP-CIDR,127.0.0.0/8,DIRECT,no-resolve','IP-CIDR,10.0.0.0/8,DIRECT,no-resolve','IP-CIDR,192.168.0.0/16,DIRECT,no-resolve','IP-CIDR,172.16.0.0/12,DIRECT,no-resolve','DOMAIN-SUFFIX,cn,DIRECT','GEOSITE,cn,DIRECT','GEOIP,CN,DIRECT,no-resolve','MATCH,Route']
 const baseRules=profileRules?.length?profileRules:localRules
 const directApps=items===nodes?bypass:[]
 return {'find-process-mode':'always','mixed-port':r.port,'bind-address':host,'allow-lan':false,'external-controller':host+':'+r.ctl,secret:r.secret,mode:m,'log-level':'warning',proxies:items.map(x=>x.n),'proxy-groups':[{name:'Route',type:'select',proxies:[choice,...['Auto','Fallback',...names].filter(v=>v!==choice)]},{name:'Auto',type:'select',proxies:names},{name:'Fallback',type:'select',proxies:names}],rules:traffic.routeRules(baseRules,directApps),'geodata-mode':true,profile:{'store-selected':false},...(k==='tun'?{tun:{enable:true,device:'Mihomo',stack:'mixed','auto-route':true,'auto-detect-interface':true,'dns-hijack':['any:53']},dns:{enable:true,'enhanced-mode':'fake-ip',nameserver:['223.5.5.5','1.1.1.1']}}:{})}
}

async function api(r,url,body,signal=job?.signal){
 const timeout=url.startsWith('/group/')?25000:8500
 let res=await fetch('http://'+host+':'+r.ctl+url,{headers:{Authorization:'Bearer '+r.secret,'Content-Type':'application/json'},signal:url.includes('/delay?')&&signal?AbortSignal.any([signal,AbortSignal.timeout(timeout)]):AbortSignal.timeout(timeout),...(body?{method:url==='/configs'?'PATCH':'PUT',body:JSON.stringify(body)}:{})})
 if(!res.ok){await res.body?.cancel();throw Error('api')}
 return res.status===204?{}:res.json()
}

async function recover(){
 if(!fs.existsSync(path.join(home,'proxy-owner.json')))return 'NONE'
 return new Promise(ok=>cp.execFile('powershell.exe',['-NoProfile','-NonInteractive','-File',path.join(__dirname,'guard.ps1'),'-Recover'],{windowsHide:true,timeout:10000},(e,s)=>{
 const code=e?'FAILED':s.trim()
 if(code==='RESTORED')log('已恢复上次异常退出前的系统代理')
 if(code==='FAILED')log('代理恢复失败，请检查 Windows 代理设置')
 ok(code)
 }))
}
function ended(p,ms=4000){
 if(!p||p.exitCode!==null||p.signalCode!==null||!p.pid)return Promise.resolve()
 return new Promise(ok=>{let timer=setTimeout(ok,ms);p.once('exit',()=>{clearTimeout(timer);ok()})})
}
async function stop(){
 if(stopping)return stopping
 const r=run;if(!r)return
 run=null;r.life.abort();verified=0
 stopping=(async()=>{
 if(r.guard&&r.guard.exitCode===null){
 r.guard.stdin.end('q');await ended(r.guard,6500)
 }
 if(r.core.exitCode===null){if(r.elevated)r.core.stdin.end();else r.core.kill()}
 await ended(r.core)
 if(r.system)await recover()
 log('已停止内核')
 })()
 try{await stopping}finally{stopping=null}
}
async function start(k,m,i,nic,preflight=false,testing=null,verifiedAuto){
 if(stopping)await stopping
 assertActive()
 let r={life:new AbortController(),port:await port(),ctl:await port(),secret:token()}
 assertActive()
 r.appliedBypass=[...bypass]
 const cfg=config(r,k,m,i)
 if(testing){r.lanes=await batch.isolate(cfg,testing.download);assertActive()}
 if(nic)cfg['interface-name']=nic
 if(preflight&&m!=='direct'){
  phase='正在检查节点域名'
  await connection.fixDNS(cfg,i,job?.signal,log)
  assertActive();phase='正在启动内核'
 }
 r.elevated=k==='tun'
 if(r.elevated)phase='正在等待 Windows 管理员授权'
 let core=r.core=r.elevated?await desktop.take(job?.signal):cp.spawn(exe,['-d',home,'-f','-'],{windowsHide:true})
 run=r
 core.on('error',()=>log('无法打开 mihomo.exe'));core.stdin.on('error',()=>{})
 for(let s of [core.stdout,core.stderr])s.on('data',d=>{connection.observe(r,d);if(economy&&selected<0&&mode!=='direct')health.observe(r,d);if(/level=(error|fatal)/i.test(d.toString())&&/tun listener|start tun|tun device/i.test(d.toString()))r.tunError=true;if(/level=(error|fatal)/i.test(d.toString()))log('内核报告错误，请检查节点配置和运行权限')})
 if(r.elevated)core.stdin.write(JSON.stringify(cfg)+'\n');else core.stdin.end(JSON.stringify(cfg))
 core.on('exit',()=>{if(run===r){log('内核意外停止');stop().catch(()=>{})}})
 for(let j=0;j<65;j++){assertActive();try{r.version=(await api(r,'/version')).version;break}catch{if(core.exitCode!==null)break;await wait(100)}}
 assertActive();if(!r.version)fail('内核启动失败，请检查配置或 TUN 权限')
 if(m==='global')await api(r,'/proxies/GLOBAL',{name:'Route'})
 if(preflight&&m!=='direct')await prepareGroup(r,i,verifiedAuto)
 return r
}
async function guard(r,sys){
 assertActive();r.system=sys
 let g=r.guard=cp.spawn('powershell.exe',['-NoProfile','-NonInteractive','-File',path.join(__dirname,'guard.ps1'),process.pid+'',r.core.pid+'',r.port+'',...(sys?['-System']:[])],{windowsHide:true})
 g.stdin.on('error',()=>{});g.stderr.resume()
 let ready=await new Promise(ok=>{let t=setTimeout(()=>ok(false),8000);g.on('error',()=>ok(false));g.once('exit',()=>{clearTimeout(t);ok(false);if(run===r){log('代理看护已退出');stop().catch(()=>{})}});g.stdout.on('data',d=>{if(d.toString().includes('READY')){clearTimeout(t);ok(true)}})})
 assertActive();if(!ready)fail('看护启动失败，请关闭已有系统代理或 PAC，并检查 PowerShell 脚本权限')
}

async function verifyProxy(r,direct=false){
 const ok=await connection.probe(r,direct,job?.signal,()=>{assertActive();if(run!==r)fail('内核已停止。')})
 if(!ok)log(connection.reason(r))
 return ok
}

async function delay(r,n,timeout=7500){
 for(const address of [target,'https://www.cloudflare.com/cdn-cgi/trace']){
  if(run!==r||job?.signal.aborted)return 0
  try{let t=await api(r,'/proxies/'+n+'/delay?timeout='+timeout+'&url='+encodeURIComponent(address));if(t.delay>0)return t.delay}catch{}
 }
 return 0
}
function checkNetwork(k){
 const adapters=Object.entries(require('os').networkInterfaces())
 if(adapters.some(([name,list])=>/Elephant Network|^Mihomo$|^Clash( Mi)?$|^Meta Tunnel$/i.test(name)&&list.some(x=>!x.internal)))
 {
  if(k==='local')log('检测到其他代理的虚拟网卡，本地端口连接可能受影响。')
  else fail('检测到其他代理的虚拟网卡。请先断开 Elephant 等客户端的 TUN，再连接。')
 }
 if(k==='tun'){
 const proxy=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"$v=Get-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings';if($v.ProxyEnable -or $v.AutoConfigURL){exit 2}"],{windowsHide:true,timeout:6000})
 if(proxy.status!==0)fail('请先关闭正在使用的系统代理或 PAC，再开启 TUN。')

 }
}


async function measureQuality(r,signal,progress,all=nodes.map((_,i)=>i)){
 const stats={}
 if(signal)require('node:events').setMaxListeners(nodes.length+20,signal)
 let done=0
 function check(){if(run!==r||signal?.aborted||quitting)fail('操作已取消')}
 await batch.pool(all,all.length,async i=>{
  const samples=[]
  for(let round=0;round<3;round++){
   check()
   let ms=0
   try{
    const result=await api(r,'/proxies/XF'+i+'/delay?timeout=3600&url='+encodeURIComponent(target),undefined,signal)
    ms=Number(result.delay)||0
   }catch{}
   check()
   samples.push(ms)
   if(progress)progress(++done,all.length*3,i,round===2?quality.summarize(samples):null)
   if(round<2)await wait(100)
  }
  stats[i]=quality.summarize(samples)
 })
 return stats
}
async function prepareGroup(r,index,previous){
 if(index>=0)return
 const auto=index===-1,group=choiceFor(index)
 const key=auto?'autoIndex':'fallbackIndex'
 const period=auto?health.autoPeriod:health.fallbackPeriod
 const controller=new AbortController()
 function probeSignal(){return AbortSignal.any([controller.signal,r.life.signal,...(!background&&job?[job.signal]:[])])}
 let background=false,signal=probeSignal()
 function check(){
  if(run!==r||signal.aborted||quitting||background&&(busy||selected!==index||mode==='direct'))fail('选线已取消。')
 }
 async function probe(i,backup=false){
  check()
  const url=backup?'https://cp.cloudflare.com/generate_204':target
  try{
   const result=await api(r,'/proxies/XF'+i+'/delay?timeout=3600&url='+encodeURIComponent(url),undefined,signal)
   check()
   return Number(result.delay)||0
  }catch{check();return 0}
 }
 async function rank(indices,current){
  // Sample each candidate once and spend the other two probes on the short list.
  if(economy&&indices.length>3){
   require('node:events').setMaxListeners(nodes.length+16,signal)
   const once=await Promise.all(indices.map(async i=>[i,await probe(i)]))
   check()
   samplesByNode={};delays={}
   for(const [i,ms] of once){
    samplesByNode[i]=quality.summarize([ms]);delays[i]=ms
   }
   const finalists=once.filter(([,t])=>t>0).sort((a,b)=>a[1]-b[1]).slice(0,3)
   if(!finalists.length)return -1
   await Promise.all(finalists.map(async ([i,first])=>{
    const times=[first]
    for(let j=0;j<2;j++){
     await wait(100);times.push(await probe(i))
    }
    check()
    const q=quality.summarize(times)
    samplesByNode[i]=q;delays[i]=q.median
   }))
   const ranked=Object.fromEntries(finalists.map(([i])=>[i,samplesByNode[i]]))
   const best=quality.best(ranked,speeds,current)
   if(indices.length===nodes.length&&best>=0)lastRanking=Date.now()
   return best
  }
  if(!indices.length)return -1
  const fresh=await measureQuality(r,signal,background?null:(done,total)=>{phase='综合选线 · 已检测 '+done+' / '+total+' 次'},indices)
  check()
  const winner=quality.best(fresh,speeds,current)
  Object.assign(samplesByNode,fresh)
  for(const [i,q] of Object.entries(fresh))delays[i]=q.median
  if(indices.length===nodes.length)lastRanking=Date.now()
  return winner
 }
 async function apply(i){
  check()
  await api(r,'/proxies/'+group,{name:'XF'+i})
  r.snapshot=null
  r.activeName='XF'+i;r[key]=i
  log(label(index)+' · '+label(i))
 }
 const manager=health.create({count:nodes.length,probe,rank,apply})
 if(!r.monitors)r.monitors={}
 if(Number.isInteger(previous)&&nodes[previous]){
  await apply(previous)
  manager.accept(previous)
 }else{
  phase=auto?'综合选线 · 正在查找可用线路':'故障转移 · 正在按顺序检查'
  const cached=auto&&Date.now()-lastRanking<health.freshness?quality.best(Object.fromEntries(Object.entries(samplesByNode).filter(([,q])=>q.total===3)),speeds,r[key]??-1):-1
  if(await manager.initial(auto,cached)<0)fail('未找到可用线路，请检查网络或更新订阅。')
 }
 r.monitors[index]?.controller.abort()
 r.monitors[index]={controller,period,async refresh(){
  background=true;signal=AbortSignal.any([probeSignal(),r.checkCancel.signal])
  return manager.refresh(auto,economy)
 }}
 r.nextCheck=Date.now()+period;health.reset(r)
}
async function refreshGroup(r,index){
 const monitor=r.monitors?.[index]
 if(!monitor||r.refreshing||!health.due(r,economy))return
 r.refreshing=true;r.checkCancel=new AbortController()
 try{
  const next=await monitor.refresh()
  if(next<0)log('本轮未找到可用替补，下次出现连接错误时再检查。')
  health.reset(r)
 }
 catch{if(run===r&&!busy)log('本轮线路检查未完成，稍后重试。')}
 finally{r.cooldown=Date.now()+60000;r.nextCheck=Date.now()+monitor.period;r.refreshing=false;r.checkCancel=null}
}
async function liveSet(b){
 const r=run,old=selected,oldMode=mode
 const i=Number.isInteger(b.i)&&b.i>=-2&&b.i<nodes.length?b.i:old
 const m=['rule','global','direct'].includes(b.mode)?b.mode:mode
 if(b.kind&&b.kind!==kind)fail('切换接管方式前请先断开。')
 async function apply(idx,next){
  await api(r,'/proxies/Route',{name:choiceFor(idx)})
  if(next==='global')await api(r,'/proxies/GLOBAL',{name:'Route'})
  if(m!==oldMode)await api(r,'/configs',{mode:next})
 }
 phase='正在验证新线路'
 try{
  if(oldMode==='direct'&&m==='direct'&&i!==old)fail('请先切换到按规则分流或全部走代理。')
  if(m!=='direct'&&(i!==old||oldMode==='direct'))await prepareGroup(r,i)
  await apply(i,m)
  if(m!=='direct'&&!await verifyProxy(r))fail(connection.reason(r)+' 已恢复原选择。')
  assertActive()
 }catch(e){
  if(run===r)try{await apply(old,oldMode)}catch{await stop();fail('恢复原线路失败，已断开。')}
  if(e.safe)throw e
  fail('新线路验证失败，已恢复原选择。')
 }
 if(i!==old||m!==oldMode){r.problemAt=0;r.lastGood=0}
 r.snapshot=null;selected=i;mode=m;verified=m==='direct'?0:Date.now();log('已切换，现有应用长连接可能需重新打开。');await persist()
}
async function runSpeed(){
 if(!nodes.length)fail('请先导入订阅')
 if(run?.since&&mode==='direct')fail('请先选择按规则分流或全部走代理。')
 let temp=!run
 report=''
 try{
  phase='正在测下载速度'
  const r=run||await start('local','global',selected,undefined,true)
  assertActive()
  let i=selected
  if(i<0){const p=(await api(r,'/proxies')).proxies;const n=p[p.Route.now]?.now;if(/^XF\d+$/.test(n))i=Number(n.slice(2))}
  const v=await measure(r.port,job?.signal,256*1024)
  assertActive()
  speeds[i]=v
  report=label(i)+' · 平均 '+v.mbps.toFixed(2)+' Mbps · '+(v.mbps/8).toFixed(2)+' MB/s'+(v.partial?'（部分样本）':'')+' · '+v.seconds.toFixed(1)+' 秒'
  log(report)
 }catch(e){assertActive();fail(e.safe?e.message:'下载测试未完成，检查线路或稍后重试。')}finally{if(temp)await stop()}
}
async function runBatch(download,includeDelay,width,requested){
 const size=[65536,262144,2097152].includes(+requested)?+requested:65536
 if(!nodes.length)fail('请先导入订阅')
 if(run?.since)fail('请先断开连接，再批量测速。')
 const total=nodes.length,all=nodes.map((_,i)=>i)
 const limit=width==='all'?total:Math.min(total,[1,6,12].includes(+width)?+width:6)
 const signal=job.signal
 require('node:events').setMaxListeners(total+20,signal)
 report=''
 if(includeDelay){lastRanking=0;delays={};samplesByNode={}}
 if(download)speeds={}
 let done=0,usable=0,fast=0,r
 function check(){
  assertActive()
  if(run!==r)fail('测速内核已停止。')
 }
 try{
  phase='正在启动测速内核'
  r=await start('local','rule',0,undefined,false,{download})
  r.errors=new Set()
  if(includeDelay){
   await measureQuality(r,signal,(count,maximum,i,stats)=>{
    phase='延迟并测 · '+count+' / '+maximum+' 次'
    if(stats){
     samplesByNode[i]=stats;delays[i]=stats.median
     if(stats.median)usable++
    }
   })
  }
  check()
  if(includeDelay)lastRanking=Date.now()
  const candidates=includeDelay?all.filter(i=>delays[i]>0):all
  const concurrent=Math.min(limit,candidates.length)
  if(download&&concurrent){
   done=0
   const progress=()=>{phase='下载测速 · '+concurrent+' 条并发 · 已完成 '+done+' / '+candidates.length}
   progress()
   await batch.pool(candidates,concurrent,async i=>{
    check()
    let result
    try{result=await batch.download(r.lanes[i],signal,size)}catch{result={error:true}}
    check()
    speeds[i]=result
    if(!result.error)fast++
    done++;progress()
   })
  }
  report=(includeDelay?'延迟 '+usable+' / '+total+' 条通过。':'')+
   (download&&concurrent?'下载 '+fast+' / '+candidates.length+' 条完成。样本共 '+(Object.values(speeds).reduce((sum,v)=>sum+(v.bytes||0),0)/1048576).toFixed(2)+' MiB。'+(concurrent>1?'并发共享带宽，结果仅供比较。':''):'')+
   (download&&includeDelay&&usable<total?'跳过 '+(total-usable)+' 条未通过线路。':'')
  if((includeDelay?!usable:!fast)&&r.errors.size)report+=' '+connection.reason(r)
  log(report)
 }finally{
  await stop()
  if(signal.aborted){report='已取消，已保留完成的测速结果。';log(report)}
 }
}
async function action(b){
 if(b.a==='stop'){desktop.release();return stop()}
 if(b.a==='speed')return runSpeed()
 if(b.a==='test')return runBatch(false,true)
 if(b.a==='speedAll')return runBatch(true,false,b.width,b.bytes)
 if(b.a==='testAll')return runBatch(true,true,b.width,b.bytes)
 if(b.a==='economy'){
  if(!profileId)fail('请先添加订阅。')
  if(run?.refreshing){
   run.checkCancel?.abort()
   await run.refreshTask?.catch(()=>{})
  }
  const next=b.enabled===true
  const records=upsert({...currentRecord(),economy:next})
  if(remember)await saveRecords(records,profileId)
  profiles=records;economy=next
  if(run){
   health.reset(run)
   run.nextCheck=Date.now()+(run.monitors?.[selected]?.period||health.autoPeriod)
  }
  log(next?'已开启省流选线，连接正常时不发检测请求。':'已恢复定时检查线路。')
  return
 }
 if(b.a==='appRoute'){
  if(!profileId)fail('请先添加订阅。')
  if(typeof b.app!=='string'||!traffic.validApp(b.app))fail('请输入应用的进程名，例如 steam.exe。')
  const name=b.app.toLowerCase()
  if(b.direct&&bypass.length>=50&&!bypass.includes(name))fail('最多可保存 50 个应用。')
  const next=b.direct?traffic.cleanList([...bypass,name]):bypass.filter(x=>x!==name)
  const records=upsert({...currentRecord(),bypass:next})
  if(remember)await saveRecords(records,profileId)
  profiles=records;bypass=next
  log(name+(b.direct?' 已加入直连列表':' 已移出直连列表')+(run?.since?'，重连后生效。':'。'))
  return
 }
 if(b.a==='prefs'){
  if(!profileId)fail('请先导入订阅')
  const keep=!!b.save
  const hours=keep&&source.startsWith('https://')&&[6,12,24].includes(b.hours)?b.hours:0
  const records=upsert({...currentRecord(),remember:keep,refreshHours:hours})
  await saveRecords(records,profileId)
  profiles=records;remember=keep;refreshHours=hours;schedule()
  log(keep?'已加密保存当前订阅':'已移除当前订阅的本机副本');return
 }
 if(b.a==='fav'){
  const name=nodes[b.i]?.label;if(!name)return
  favorites=favorites.includes(name)?favorites.filter(n=>n!==name):[...favorites,name]
  return persist()
 }
 if(run?.since&&b.a==='set'){
  if(run.refreshing){
   const active=run
   active.checkCancel?.abort()
   await active.refreshTask?.catch(()=>{})
   assertActive();if(active!==run)fail('连接已断开。')
  }
  if(b.kind==='tun'&&kind!=='tun'&&b.reconnect){
   phase='请在 Windows 授权窗口中确认'
   await desktop.authorize(job?.signal)
   assertActive()
   await stop()
   kind='tun'
   await persist()
   return action({a:'connect'})
  }
  return liveSet(b)
 }
 if(run?.since)fail('请先断开连接，再管理订阅或筛选线路。')
 if(b.a==='switch'){
  const next=profiles.find(x=>x.id===b.id)
  if(!next)fail('找不到要切换的订阅。')
  if(next.remember)await saveRecords(profiles,next.id)
  useProfile(next)
  log('已切换到 '+activeProfile+' · '+nodes.length+' 条线路');return
 }
 if(b.a==='load')return load(b.s||source,b.s?!!b.save:remember)
 if(b.a==='clear'){
  const remaining=profiles.filter(x=>x.id!==profileId)
  if(remember)await saveRecords(remaining,remaining[0]?.id)
  results.delete(profileId)
  profiles=remaining;useProfile(remaining[0])
  log(remaining.length?'已删除当前订阅，切换到 '+activeProfile:'已清空所有订阅')
  return
 }
 if(['system','tun','local'].includes(b.kind)){
  if(b.kind==='tun'&&kind!=='tun'){
   phase='请在 Windows 授权窗口中确认'
   await desktop.authorize(job?.signal)
   assertActive()
  }
  if(b.kind!=='tun')desktop.release()
  kind=b.kind
 }
 if(['rule','global','direct'].includes(b.mode))mode=b.mode
 if(Number.isInteger(b.i)&&b.i>=-2&&b.i<nodes.length)selected=b.i
 if(b.a==='set')return persist()
 if(!nodes.length)fail('请先在订阅页导入订阅')
 if(b.a==='physical'){
  lastRanking=0
  phase='正在识别物理网卡'
  let info=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-NetAdapter -Physical | Where-Object Status -eq Up | Select-Object -ExpandProperty Name"],{windowsHide:true,encoding:'utf8',timeout:12000})
  let names=(info.stdout||'').trim().split(/\r?\n/).filter(n=>require('os').networkInterfaces()[n]?.some(x=>x.family==='IPv4'))
  if(names.length!==1)fail('无法唯一确定物理网卡，请只保留一个可用的 Wi-Fi 或有线连接。')
  let nic=names[0],hits=[],done=0
  report='';delays={};samplesByNode={}
  try{
   let r=await start('local','rule',0,nic)
   if((await api(r,'/configs'))['interface-name']!==nic)fail('绑定物理网卡失败，已停止筛选。')
   let j=0
   phase='正在直连筛选 · '+nic
   await Promise.all(Array.from({length:6},async()=>{
    while(j<nodes.length&&run===r&&!job?.signal.aborted){
     let i=j++,n='XF'+i
     let t=await delay(r,n)
     if(t){await wait(450);let next=await delay(r,n);t=next?Math.round((t+next)/2):0}
     delays[i]=t
     if(t)hits.push(i)
     phase='直连筛选 · '+(++done)+' / '+nodes.length
    }
   }))
   assertActive();if(run!==r)fail('检测内核已退出，请重试。')
   if(hits.length)selected=hits.sort((x,y)=>delays[x]-delays[y])[0]
   report=nic+' · '+hits.length+' / '+nodes.length+' 条通过两次检测。'+(hits.length?'已选中平均延迟最低的线路，连接前请关闭其他 TUN。':'没有稳定线路，建议换网络或联系节点服务方。')
   log(report);await persist()
  }finally{await stop()}
  return
 }
 if(b.a!=='connect')return
 try{
 phase='正在检查网络环境';checkNetwork(kind)
 phase='正在启动内核';let r=await start('local',mode,selected,undefined,true)
 phase='正在验证 HTTPS 转发';if(mode!=='direct'&&!await verifyProxy(r))fail(connection.reason(r)+(kind==='system'?' 未开启系统代理。':kind==='tun'?' 未开启虚拟网卡。':''))
 if(kind==='tun'){
  const verifiedAuto=selected===-2?r.fallbackIndex:r.autoIndex
  await stop()
  checkNetwork(kind)
  phase='正在启用虚拟网卡'
  r=await start('tun',mode,selected,undefined,true,null,verifiedAuto)
  // The elevated bridge watches its control pipe and owns the TUN core.
  phase='正在验证整机接管'
  await wait(1100)
  const active=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"$a=Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Name -eq 'Mihomo' };if(!$a -or !(Get-NetRoute -AddressFamily IPv4 -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue | Where-Object DestinationPrefix -match '/[012]$')){exit 2}"],{windowsHide:true,timeout:8500})
  if(active.status!==0)fail('没有确认虚拟网卡或接管路由，已停止 TUN。')
  if(r.tunError||run!==r||!(await api(r,'/configs')).tun?.enable)fail('虚拟网卡启动失败，请检查管理员权限或改用日常上网。')
  if(mode!=='direct'&&!await verifyProxy(r,true))fail('开启 TUN 后检测失败，已停止接管。'+connection.reason(r))
 }
 phase='正在设置网络';if(kind!=='tun')await guard(r,kind==='system')
 if(run!==r)fail('内核已停止')
 assertActive();r.since=Date.now();verified=mode==='direct'?0:r.since;log('已连接 Mihomo '+r.version)
 }catch(e){await stop();throw e}
}

function readStats(r){
 if(r.reading)return r.reading
 if(r.snapshot&&Date.now()-r.snapshot.at<900)return Promise.resolve(r.snapshot.data)
 const at=Date.now()
 r.reading=Promise.all([api(r,'/connections'),api(r,'/proxies/Route')]).then(([v,group])=>{
  const current=group.now==='Auto'?'XF'+r.autoIndex:group.now==='Fallback'?'XF'+r.fallbackIndex:group.now
  const data={uploadTotal:v.uploadTotal,downloadTotal:v.downloadTotal,traffic:traffic.track(r,v),node:current}
  if(run===r)r.snapshot={at,data}
  return data
 }).finally(()=>{r.reading=null})
 return r.reading
}
async function state(){
 let r=run,stats={},current='',unreachable=false
 if(r?.since)try{
  stats=await readStats(r)
  current=stats.node||''
 }catch{unreachable=true;stats=r.snapshot?.data||{}}
 if(r!==run){r=null;stats={};current=''}
 const summaries=profiles.map(p=>({id:p.id,name:p.name||profileName(p.source),count:Array.isArray(p.nodes)?p.nodes.length:0,remember:!!p.remember}))
 return {release:updates.state(),economy,bypass,pendingBypass:!!r?.since&&JSON.stringify(r.appliedBypass)!==JSON.stringify(bypass),meter:stats.traffic,samplesByNode,phase,report,verified,unreachable,version:r?.version,provider:activeProfile,profileId,profiles:summaries,remember,updated,refreshHours,favorites,speeds,tray,rules:rules.length,skipped,truncated,protocols:nodes.map(x=>x.n.type.toUpperCase()+' · '+(x.n['reality-opts']?'Reality'+(x.n.flow?' · Vision':''):String(x.n.network||'tcp').toUpperCase())),names:nodes.map(x=>x.label),usage,selected,mode,kind,logs,delays,busy,since:r?.since,port:r?.since?r.port:0,up:stats.uploadTotal||0,down:stats.downloadTotal||0,current:current.startsWith('XF')?nodes[+current.slice(2)]?.label:'',refresh:source.startsWith('https://')}
}
const server=http.createServer(async(req,res)=>{
 res.setHeader('Cache-Control','no-store');res.setHeader('X-Frame-Options','DENY');res.setHeader('Referrer-Policy','no-referrer')
 if('http://'+req.headers.host!==origin)return res.writeHead(403).end()
 if(req.method==='GET'&&['/cat.ico','/favicon.ico','/cat.png'].includes(req.url)){
  const png=req.url==='/cat.png'
  res.setHeader('Content-Type',png?'image/png':'image/x-icon')
  return res.end(fs.readFileSync(path.join(__dirname,png?'cat.png':'cat.ico')))
 }
 if(req.url==='/'&&req.method==='GET'){res.setHeader('Content-Type','text/html;charset=utf-8');return res.end(fs.readFileSync('index.html','utf8'))}
 if(req.method!=='POST'||req.headers.origin!==origin||req.headers['x-key']!==key)return res.writeHead(403).end()
 try{
 last=Date.now()
 let data='';req.setEncoding('utf8');for await(const c of req){data+=c;if(data.length>2100000)fail('内容过长')}
 let b=JSON.parse(data)
 if(b.a==='window'){if(quitting)return res.end('quit');windowClosedAt=0;return desktop.watch(res)}
 if(b.a==='close'){windowClosedAt=Date.now();if(!tray)closingAt=Date.now()+800;return res.end('{}')}
 closingAt=0
 if(['releaseAuto','releaseSource','releaseCheck','releaseSkip'].includes(b.a)){
  if(quitting)fail('程序正在退出。')
  await updates.action(b)
  return res.end(JSON.stringify({release:updates.state()}))
 }
 if(b.a==='cancel'){if(job){job.abort();phase='正在取消…'}return res.end('{}')}
 if(b.a==='quit'){res.end('{}');quit();return}
 if(b.a==='stop'){job?.abort();desktop.release();await stop()}
 else if(b.a!=='state')await doJob(b)
 res.end(JSON.stringify(await state()))
 }catch(e){res.end(JSON.stringify({error:e.safe?e.message:'操作失败，请检查订阅格式、权限和网络'}))}
})
async function doJob(b){
 if(busy||quitting||restoring)fail('请等待当前操作完成')
 job=new AbortController();busy=true
 phase=({load:'正在读取订阅',test:'正在检测延迟',connect:'正在连接'})[b.a]||''
 try{return await action(b)}catch(e){assertActive();throw e}finally{busy=false;phase='';job=null}
}
function quit(){
 if(shutdown)return shutdown
 quitting=true;job?.abort();desktop.release()
 const closed=desktop.closeWindows()
 shutdown=(async()=>{
  await stop()
  for(let n=0;busy&&n<65;n++)await wait(100)
  await stop();await closed;process.exit(0)
 })()
 return shutdown
}
let updatesTick=Date.now(),opening,launchedAt=0
async function show(){
 if(!origin||quitting||opening)return
 closingAt=0;last=Date.now()
 opening=true
 try{
  const found=await new Promise(ok=>cp.execFile(path.join(__dirname,'CloseWindow.exe'),['--focus'],{windowsHide:true,timeout:4000},err=>ok(!err)))
  if(found||quitting)return
  // A live page may still be initializing, or WMI may be unavailable.
  if(!windowClosedAt&&desktop.focusWindow())return
  if(Date.now()-launchedAt<5000&&!windowClosedAt)return
  const edge=[process.env['ProgramFiles(x86)'],process.env.ProgramFiles,process.env.LOCALAPPDATA].filter(Boolean).map(dir=>path.join(dir,'Microsoft','Edge','Application','msedge.exe')).find(f=>fs.existsSync(f))
  if(!edge){console.error('未找到 Microsoft Edge');process.exitCode=1;server.close();return}
  launchedAt=Date.now();windowClosedAt=0
  const child=cp.spawn(edge,['--app='+origin+'/#'+key,'--window-size=890,790','--disable-background-timer-throttling','--no-first-run','--user-data-dir='+path.join(home,'window')],{stdio:'ignore',detached:true})
  child.on('error',()=>{console.error('无法打开 Microsoft Edge');quit()});child.unref()
 }finally{opening=false}
}
async function tick(){
 if(quitting)return
 if(!busy&&Date.now()-updatesTick>60000){updatesTick=Date.now();updates.check().catch(()=>{})}
 if(!tray&&((closingAt&&Date.now()>closingAt)||Date.now()-last>90000))return quit()
 if(run?.since&&!run.reading&&Date.now()-(run.snapshot?.at||0)>3000)readStats(run).catch(()=>{})
 if(!busy&&run?.since&&selected<0&&mode!=='direct'&&run.monitors?.[selected]&&!run.refreshing&&health.due(run,economy)){
  const r=run
  r.refreshTask=refreshGroup(r,selected)
  await r.refreshTask
 }
 if(!busy&&!run&&remember&&source.startsWith('https://')&&nextRefresh&&Date.now()>=nextRefresh){
  schedule()
  try{await doJob({a:'load'})}catch{log('自动更新失败，已保留当前线路')}
 }
}
if(require.main===module){
 const initial=process.argv.includes('--tray-import')||process.argv.includes('--import-stdin')
 let input
 if(tray||initial){
  const rl=require('node:readline').createInterface({input:process.stdin,crlfDelay:Infinity})
  let first=initial,accept
  if(first)input=new Promise(resolve=>{accept=resolve})
  rl.on('line',line=>{
   if(first){first=false;accept(line);return}
   if(line==='quit')quit()
   if(line==='stop'){job?.abort();desktop.release();stop().catch(()=>{})}
   if(line==='show')show()
  })
  rl.on('close',()=>{if(first)accept('');if(tray)quit()})
 }
 server.listen(process.argv.includes('--import-stdin')?0:17964,host,async()=>{
  origin='http://'+host+':'+server.address().port
  restoring=true
  await recover()
  await restore()
  if(input)try{await load(await input,false);console.log('Imported',nodes.length)}catch(e){report=e.safe?e.message:'导入失败';log(report)}
  input=null;restoring=false
  show()
  setTimeout(()=>updates.check().catch(()=>{}),6000).unref()
  setInterval(tick,1000).unref()
 })
 server.on('error',()=>{console.error('小付 VPN 已打开或端口已占用');process.exit(1)})
 process.on('SIGINT',quit);process.on('SIGTERM',quit)
}
module.exports={load,start,guard,stop,api,state,action,config,doJob,restore}

