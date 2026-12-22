'use strict'
const fs=require('fs'),http=require('http'),net=require('net'),cp=require('child_process'),path=require('path')
const token=()=>require('crypto').randomBytes(24).toString('hex'),key=token(),host='127.0.0.1',wait=n=>new Promise(r=>setTimeout(r,n)),target='https://www.gstatic.com/generate_204'
const vault=require('./vault.cjs'),{receive}=require('./profiles.cjs'),{measure}=require('./speed.cjs')
const tray=process.argv.includes('--tray')
let rules=[],updated=0,remember=false,speeds={},favorites=[],job,quitting,shutdown,stopping,refreshHours=0,nextRefresh=0,activeProfile='临时导入',verified=0,closingAt=0,restoring=false
const home=path.join(process.env.LOCALAPPDATA,'XiaoFuVPN'),exe=path.join(__dirname,'mihomo.exe')
fs.mkdirSync(home,{recursive:true})
let report='',phase='',nodes=[],source='',usage={},selected=0,mode='rule',kind='system',run,busy=false,last=Date.now(),origin,logs=[],delays={}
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
function useProfile(p){
 nodes=p.nodes;usage=p.usage;source=p.source;rules=p.rules||[];updated=p.updated
 report='';delays={};speeds={};verified=0
 activeProfile=source.startsWith('https://tv1x1ezy.pages.dev/')?'CFPilot':source.startsWith('https://')?'edgetunnel':'本地配置'
}
function snapshot(){return {nodes,usage,source,rules,updated,selected,mode,kind,favorites,refreshHours}}
async function persist(){
 if(remember)try{await vault.save(snapshot())}catch{fail('Windows 加密保存失败，当前配置仅本次可用。')}
}
function schedule(){nextRefresh=refreshHours?Date.now()+3600000*refreshHours:0}
async function restore(){
 if(!vault.exists())return
 try{
  const p=await vault.read()
  if(!p?.nodes?.length||!p.source)throw Error()
  useProfile(p);remember=true;selected=p.selected??0;mode=p.mode||'rule';kind=p.kind||'system'
  favorites=p.favorites||[];refreshHours=p.refreshHours||0;schedule()
  if(nextRefresh&&updated+refreshHours*3600000<Date.now())nextRefresh=Date.now()+3000
  log('已从 Windows 加密存储恢复 '+nodes.length+' 条线路')
 }catch{log('已保存的订阅无法读取，请重新导入。')}
}
async function load(s,save=remember){
 const p=await receive(s,job?.signal)
 assertActive()
 const old=source===p.source,previous=label(selected)
 let idx=old?(selected<0?selected:p.nodes.findIndex(x=>x.label===previous)):0
 if(selected>=0&&idx<0)idx=0
 const cfg=config({},'local','rule',0,p.nodes,p.rules)
 delete cfg['external-controller'];delete cfg.secret;delete cfg['mixed-port']
 await new Promise((ok,no)=>{
  const c=cp.execFile(exe,['-d',home,'-t','-f','-'],{windowsHide:true,timeout:16000},err=>err?no(Object.assign(Error('订阅未通过内核校验，已保留上次线路。'),{safe:true})):ok())
  c.stdin.on('error',()=>{});c.stdin.end(JSON.stringify(cfg))
 })
 assertActive()
 const fav=old?favorites.filter(x=>p.nodes.some(n=>n.label===x)):[]
 if(save){
  try{await vault.save({...p,selected:idx,mode,kind,favorites:fav,refreshHours:old?refreshHours:0})}
  catch{fail('无法加密保存，请取消勾选“记住订阅”重试。')}
 }
 if(!save&&remember)vault.forget()
 useProfile(p);remember=save;selected=idx;favorites=fav;if(!old)refreshHours=0
 schedule();log(activeProfile+' 已导入 '+nodes.length+' 条线路 · '+rules.length+' 条订阅规则')
}
function port(){return new Promise((ok,no)=>{let s=net.createServer().on('error',no).listen(0,host,()=>{let p=s.address().port;s.close(()=>ok(p))})})}
function config(r,k,m,i,items=nodes,profileRules=rules){
 let names=items.map(x=>x.n.name),choice=i===-1?'Auto':i===-2?'Fallback':names[i]
 let localRules=['IP-CIDR,127.0.0.0/8,DIRECT,no-resolve','IP-CIDR,10.0.0.0/8,DIRECT,no-resolve','IP-CIDR,192.168.0.0/16,DIRECT,no-resolve','IP-CIDR,172.16.0.0/12,DIRECT,no-resolve','DOMAIN-SUFFIX,cn,DIRECT','MATCH,Route']
 return {'mixed-port':r.port,'bind-address':host,'allow-lan':false,'external-controller':host+':'+r.ctl,secret:r.secret,mode:m,'log-level':'warning',proxies:items.map(x=>x.n),'proxy-groups':[{name:'Route',type:'select',proxies:[choice,...['Auto','Fallback',...names].filter(v=>v!==choice)]},...['Auto','Fallback'].map((name,j)=>({name,type:j?'fallback':'url-test',url:target,interval:300,lazy:true,proxies:names}))],rules:profileRules?.length?profileRules:localRules,'geodata-mode':true,profile:{'store-selected':false},...(k==='tun'?{tun:{enable:true,device:'Mihomo',stack:'mixed','auto-route':true,'auto-detect-interface':true,'dns-hijack':['any:53']},dns:{enable:true,'enhanced-mode':'fake-ip',nameserver:['223.5.5.5','1.1.1.1']}}:{})}
}

async function api(r,url,body){
 let res=await fetch('http://'+host+':'+r.ctl+url,{headers:{Authorization:'Bearer '+r.secret,'Content-Type':'application/json'},signal:url.includes('/delay?')&&job?AbortSignal.any([job.signal,AbortSignal.timeout(8500)]):AbortSignal.timeout(8500),...(body?{method:url==='/configs'?'PATCH':'PUT',body:JSON.stringify(body)}:{})})
 if(!res.ok)throw Error('api')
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
 run=null;verified=0
 stopping=(async()=>{
 if(r.guard&&r.guard.exitCode===null){
 r.guard.stdin.end('q');await ended(r.guard,6500)
 }
 if(r.core.exitCode===null)r.core.kill()
 await ended(r.core)
 if(r.system)await recover()
 log('已停止内核')
 })()
 try{await stopping}finally{stopping=null}
}
async function start(k,m,i,nic){
 if(stopping)await stopping
 assertActive()
 let r={port:await port(),ctl:await port(),secret:token()}
 assertActive()
 let core=r.core=cp.spawn(exe,['-d',home,'-f','-'],{windowsHide:true})
 run=r
 core.on('error',()=>log('无法打开 mihomo.exe'));core.stdin.on('error',()=>{})
 for(let s of [core.stdout,core.stderr])s.on('data',d=>{if(/level=(error|fatal)/i.test(d.toString())&&/tun listener|start tun|tun device/i.test(d.toString()))r.tunError=true;if(/level=(error|fatal)/i.test(d.toString()))log('内核报告错误，请检查节点配置和运行权限')})
 const cfg=config(r,k,m,i)
 if(nic)cfg['interface-name']=nic
 core.stdin.end(JSON.stringify(cfg))
 core.on('exit',()=>{if(run===r){log('内核意外停止');stop().catch(()=>{})}})
 for(let j=0;j<65;j++){assertActive();try{r.version=(await api(r,'/version')).version;break}catch{if(core.exitCode!==null)break;await wait(100)}}
 assertActive();if(!r.version)fail('内核启动失败，请检查配置或 TUN 权限')
 if(m==='global')await api(r,'/proxies/GLOBAL',{name:'Route'})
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
 for(const url of [target,'https://www.cloudflare.com/cdn-cgi/trace']){
  assertActive();if(run!==r)return false
  const ok=await new Promise(resolve=>cp.execFile('curl.exe',['-q',...(direct?['--noproxy','*']:['--noproxy','','--proxy','http://127.0.0.1:'+r.port]),'--max-time','9','-s','-o','NUL','-w','%{http_code}',url],{windowsHide:true,timeout:11000,signal:job?.signal},(err,out)=>resolve(!err&&out.trim()===(url===target?'204':'200'))))
  assertActive();if(ok)return true
 }
 return false
}

async function delay(r,n){
 for(const address of [target,'https://www.cloudflare.com/cdn-cgi/trace']){
  if(run!==r||job?.signal.aborted)return 0
  try{let t=await api(r,'/proxies/'+n+'/delay?timeout=7500&url='+encodeURIComponent(address));if(t.delay>0){if(address!==target)log('备用检测地址可达');return t.delay}}catch{}
 }
 return 0
}
function checkNetwork(k){
 if(k==='local')return
 const adapters=Object.entries(require('os').networkInterfaces())
 if(adapters.some(([name,list])=>/Elephant Network|^Mihomo$|^Clash( Mi)?$|^Meta Tunnel$/i.test(name)&&list.some(x=>!x.internal)))
 fail('检测到其他代理的虚拟网卡。请先断开 Elephant 等客户端的 TUN，再连接。')
 if(k==='tun'){
 const proxy=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"$v=Get-ItemProperty 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings';if($v.ProxyEnable -or $v.AutoConfigURL){exit 2}"],{windowsHide:true,timeout:6000})
 if(proxy.status!==0)fail('请先关闭正在使用的系统代理或 PAC，再开启 TUN。')
 let result=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command','if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){exit 1}'],{windowsHide:true,timeout:6000})
 if(result.status!==0)fail('整机接管需要管理员权限。请右键以管理员身份运行小付 VPN，或选择日常上网。')
 }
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
  await apply(i,m)
  if(m!=='direct'&&!await verifyProxy(r))throw Error()
  assertActive()
 }catch(e){
  if(run===r)try{await apply(old,oldMode)}catch{await stop();fail('恢复原线路失败，已断开。')}
  if(e.safe)throw e
  fail('新线路验证失败，已恢复原选择。')
 }
 selected=i;mode=m;verified=m==='direct'?0:Date.now();log('已切换，现有应用长连接可能需重新打开。');await persist()
}
async function runSpeed(){
 if(!nodes.length)fail('请先导入订阅')
 if(run?.since&&mode==='direct')fail('请先选择按规则分流或全部走代理。')
 let temp=!run
 report=''
 try{
  phase='正在测下载速度'
  const r=run||await start('local','global',selected)
  assertActive()
  let i=selected
  if(i<0){const p=(await api(r,'/proxies')).proxies;const n=p[p.Route.now]?.now;if(/^XF\d+$/.test(n))i=Number(n.slice(2))}
  const v=await measure(r.port,job?.signal)
  assertActive()
  speeds[i]=v
  report=label(i)+' · 平均 '+v.mbps.toFixed(2)+' Mbps · '+(v.mbps/8).toFixed(2)+' MB/s'+(v.partial?'（部分样本）':'')+' · '+v.seconds.toFixed(1)+' 秒'
  log(report)
 }catch(e){assertActive();fail(e.safe?e.message:'下载测试未完成，检查线路或稍后重试。')}finally{if(temp)await stop()}
}
async function runBatch(download,includeDelay){
 if(!nodes.length)fail('请先导入订阅')
 if(run?.since)fail('批量下载测速前请先断开连接，避免切换正在使用的线路。')
 report=''
 if(includeDelay){delays={};speeds={}}
 else speeds={}
 const total=nodes.length
 const maxBytes=2*1024*1024
 let completed=0,usable=0,fast=0
 let r
 try{
  phase='正在启动测速内核'
  r=await start('local','global',selected)
  for(let i=0;i<total;i++){
   assertActive()
   if(run!==r)fail('测速内核已停止。')
   let latency
   if(includeDelay){
    phase='正在测延迟 · '+(i+1)+' / '+total
    latency=delays[i]=await delay(r,'XF'+i)
   }
   if(download && (!includeDelay || latency)){
    assertActive()
    phase='正在测下载 · '+(i+1)+' / '+total+' · 最多 2 MiB/条'
    try{
     await api(r,'/proxies/Route',{name:'XF'+i})
     assertActive()
     const result=await measure(r.port,job?.signal,maxBytes)
     assertActive()
     speeds[i]=result
     fast++
    }catch(e){
     assertActive()
     speeds[i]={error:true}
    }
   }
   if(latency)usable++
   completed++
  }
  report=(includeDelay?'延迟 '+usable+' / '+total+' 条可用。':'')+
   (download?'下载 '+fast+' / '+total+' 条完成，每条最多 2 MiB。':'')
  log(report)
 }finally{
  if(r)await stop()
  if(job?.signal.aborted)log('测速已取消，保留已完成的结果')
 }
}
async function action(b){
 if(b.a==='stop')return stop()
 if(b.a==='speed')return runSpeed()
 if(b.a==='test')return runBatch(false,true)
 if(b.a==='speedAll')return runBatch(true,false)
 if(b.a==='testAll')return runBatch(true,true)
 if(b.a==='prefs'){
  const keep=!!b.save
  if(keep&&!nodes.length)fail('请先导入订阅')
  if(!keep){vault.forget();remember=false;refreshHours=0;schedule();log('已清除本机订阅副本');return}
  const hours=[0,6,12,24].includes(b.hours)?b.hours:0
  await vault.save({...snapshot(),refreshHours:hours})
  remember=true;refreshHours=hours;schedule();log('已加密保存订阅');return
 }
 if(b.a==='fav'){
  const name=nodes[b.i]?.label;if(!name)return
  favorites=favorites.includes(name)?favorites.filter(n=>n!==name):[...favorites,name]
  return persist()
 }
 if(run?.since&&b.a==='set')return liveSet(b)
 if(run?.since&&b.a!=='test')fail('请先断开再更新订阅或直连筛选。')
 if(b.a==='load')return load(b.s||source,b.s?!!b.save:remember)
 if(b.a==='clear'){vault.forget();remember=false;useProfile({nodes:[],usage:{},source:'',updated:0});favorites=[];selected=0;refreshHours=0;schedule();return}
 if(['system','tun','local'].includes(b.kind))kind=b.kind
 if(['rule','global','direct'].includes(b.mode))mode=b.mode
 if(Number.isInteger(b.i)&&b.i>=-2&&b.i<nodes.length)selected=b.i
 if(b.a==='set')return persist()
 if(!nodes.length)fail('请先在订阅页导入订阅')
 if(b.a==='physical'){
  phase='正在识别物理网卡'
  let info=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-NetAdapter -Physical | Where-Object Status -eq Up | Select-Object -ExpandProperty Name"],{windowsHide:true,encoding:'utf8',timeout:12000})
  let names=(info.stdout||'').trim().split(/\r?\n/).filter(n=>require('os').networkInterfaces()[n]?.some(x=>x.family==='IPv4'))
  if(names.length!==1)fail('无法唯一确定物理网卡，请只保留一个可用的 Wi-Fi 或有线连接。')
  let nic=names[0],hits=[],done=0
  report='';delays={}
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
 phase='正在启动内核';let r=await start('local',mode,selected)
 phase='正在验证 HTTPS 转发';if(mode!=='direct'&&!await verifyProxy(r))fail('HTTPS 转发未通过，请换线路重试。未开启系统代理。')
 if(kind==='tun'){
  await stop()
  checkNetwork(kind)
  phase='正在启用虚拟网卡'
  r=await start('tun',mode,selected)
  await guard(r,false)
  phase='正在验证整机接管'
  await wait(1100)
  const active=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command',"$a=Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Name -eq 'Mihomo' };if(!$a -or !(Get-NetRoute -AddressFamily IPv4 -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue | Where-Object DestinationPrefix -match '/[012]$')){exit 2}"],{windowsHide:true,timeout:8500})
  if(active.status!==0)fail('没有确认虚拟网卡或接管路由，已停止 TUN。')
  if(r.tunError||run!==r||!(await api(r,'/configs')).tun?.enable)fail('虚拟网卡启动失败，请检查管理员权限或改用日常上网。')
  if(mode!=='direct'&&!await verifyProxy(r,true))fail('线路预检通过，但开启 TUN 后检测失败。已停止接管，请改用日常上网。')
 }
 phase='正在设置网络';if(kind!=='tun')await guard(r,kind==='system')
 if(run!==r)fail('内核已停止')
 assertActive();r.since=Date.now();verified=mode==='direct'?0:r.since;log('已连接 Mihomo '+r.version)
 }catch(e){await stop();throw e}
}

async function state(){
 let r=run,stats={},current='',unreachable=false
 if(r?.since)try{stats=await api(r,'/connections');let p=(await api(r,'/proxies')).proxies;current=p[p.Route.now]?.now||p.Route.now}catch{unreachable=true}
 if(r!==run){r=null;stats={};current=''}
 return {phase,report,verified,unreachable,version:r?.version,provider:activeProfile,remember,updated,refreshHours,favorites,speeds,tray,rules:rules.length,protocols:nodes.map(x=>x.n.type.toUpperCase()+' · '+x.n.network.toUpperCase()),names:nodes.map(x=>x.label),usage,selected,mode,kind,logs,delays,busy,since:r?.since,port:r?.since?r.port:0,up:stats.uploadTotal||0,down:stats.downloadTotal||0,current:current.startsWith('XF')?nodes[+current.slice(2)]?.label:'',refresh:source.startsWith('https://')}
}
const server=http.createServer(async(req,res)=>{
 res.setHeader('Cache-Control','no-store');res.setHeader('X-Frame-Options','DENY');res.setHeader('Referrer-Policy','no-referrer')
 if('http://'+req.headers.host!==origin)return res.writeHead(403).end()
 if(req.method==='GET'&&['/cat.ico','/favicon.ico','/cat.png'].includes(req.url)){
  const png=req.url==='/cat.png'
  res.setHeader('Content-Type',png?'image/png':'image/x-icon')
  return res.end(fs.readFileSync(path.join(__dirname,png?'cat.png':'cat.ico')))
 }
 if(req.url==='/'&&req.method==='GET'){res.setHeader('Content-Type','text/html;charset=utf-8');return res.end(fs.readFileSync('index.html','utf8').replace('<title>小付 VPN</title>',process.argv.includes('--import-stdin')?'<title>小付 VPN · CFPilot</title>':'<title>小付 VPN</title>'))}
 if(req.method!=='POST'||req.headers.origin!==origin||req.headers['x-key']!==key)return res.writeHead(403).end()
 try{
 last=Date.now()
 let data='';req.setEncoding('utf8');for await(const c of req){data+=c;if(data.length>2100000)fail('内容过长')}
 let b=JSON.parse(data)
 if(b.a==='close'){if(!tray)closingAt=Date.now()+800;return res.end('{}')}
 closingAt=0
 if(b.a==='cancel'){if(job){job.abort();phase='正在取消…'}return res.end('{}')}
 if(b.a==='quit'){res.end('{}');quit();return}
 if(b.a==='stop'){job?.abort();await stop()}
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
 quitting=true;job?.abort()
 shutdown=(async()=>{
  await stop()
  for(let n=0;busy&&n<65;n++)await wait(100)
  await stop();process.exit(0)
 })()
 return shutdown
}
function show(){
 if(!origin||quitting)return
 closingAt=0;last=Date.now()
 const edge=[process.env['ProgramFiles(x86)'],process.env.ProgramFiles,process.env.LOCALAPPDATA].filter(Boolean).map(dir=>path.join(dir,'Microsoft','Edge','Application','msedge.exe')).find(f=>fs.existsSync(f))
 if(!edge){console.error('未找到 Microsoft Edge');process.exitCode=1;server.close();return}
 const child=cp.spawn(edge,['--app='+origin+'/#'+key,'--window-size=890,790','--disable-background-timer-throttling','--user-data-dir='+path.join(home,'window')],{stdio:'ignore',detached:true})
 child.on('error',()=>{console.error('无法打开 Microsoft Edge');quit()});child.unref()
}
async function tick(){
 if(quitting)return
 if(!tray&&((closingAt&&Date.now()>closingAt)||Date.now()-last>90000))return quit()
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
   if(line==='stop'){job?.abort();stop().catch(()=>{})}
   if(line==='show')show()
  })
  rl.on('close',()=>{if(first)accept('');if(tray)quit()})
 }
 server.listen(process.argv.includes('--import-stdin')?0:17964,host,async()=>{
  origin='http://'+host+':'+server.address().port
  restoring=true
  await recover()
  if(!initial)await restore()
  if(input)try{await load(await input,false);console.log('Imported',nodes.length)}catch(e){report=e.safe?e.message:'导入失败';log(report)}
  input=null;restoring=false
  show()
  setInterval(tick,1000).unref()
 })
 server.on('error',()=>{console.error('小付 VPN 已打开或端口已占用');process.exit(1)})
 process.on('SIGINT',quit);process.on('SIGTERM',quit)
}
module.exports={load,start,guard,stop,api,state,action,config,doJob,restore}

