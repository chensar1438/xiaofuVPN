'use strict'
const fs=require('fs'),http=require('http'),net=require('net'),cp=require('child_process'),path=require('path'),Y=require('yaml')
const token=()=>require('crypto').randomBytes(24).toString('hex'),key=token(),host='127.0.0.1',wait=n=>new Promise(r=>setTimeout(r,n)),target='https://www.gstatic.com/generate_204'
const home=path.join(process.env.LOCALAPPDATA,'XiaoFuVPN'),exe=path.join(__dirname,'mihomo.exe')
fs.mkdirSync(home,{recursive:true})
let report='',closing=false,phase='',nodes=[],source='',usage={},selected=0,mode='rule',kind='system',run,busy=false,last=Date.now(),origin,logs=[],delays={}
function log(s){logs.unshift(new Date().toLocaleTimeString()+'  '+s);logs.length=Math.min(12,logs.length)}
function fail(s){throw Object.assign(Error(s),{safe:true})}
function parse(s){
 s=s.trim()
 if(/^[\w+/=_\s-]+$/.test(s))s=Buffer.from(s,'base64').toString().trim()
 let a=[]
 if(/^proxies:/m.test(s)||s.startsWith('{'))a=Y.parse(s,{maxAliasCount:20}).proxies||[]
 else for(const l of s.split(/\s+/))if(l.startsWith('vless://')){
 try{let u=new URL(l),q=u.searchParams
 if(q.get('security')==='reality')continue
 a.push({ech:q.get('ech'),alpn:q.get('alpn')?.split(','),name:decodeURIComponent(u.hash.slice(1)),server:u.hostname.replace(/^\[|\]$/g,''),port:+u.port||443,type:'vless',uuid:u.username,network:q.get('type')||'tcp',tls:q.get('security')==='tls',servername:q.get('sni')||q.get('host')||u.hostname,'client-fingerprint':q.get('fp')||'chrome','ws-opts':{path:q.get('path')||'/',headers:{Host:q.get('host')||u.hostname}}})}catch{}
 }
 return a.filter(p=>p?.type==='vless'&&/^[a-f0-9]{32}$/i.test(String(p.uuid).replaceAll('-',''))&&typeof p.server==='string'&&+p.port>0&&+p.port<=65535&&['ws','tcp'].includes(p.network||'tcp')&&!p['reality-opts']).slice(0,100).map((p,i)=>{
 let n={name:'XF'+i,type:'vless',uuid:p.uuid,server:p.server,port:+p.port,network:p.network||'tcp',tls:p.tls===true,udp:true,servername:String(p.servername||p.server),'client-fingerprint':String(p['client-fingerprint']||'chrome')}
 if(n.tls&&n.servername===domain)n['ech-opts']={enable:true,'query-server-name':domain}
 else if(n.tls&&p.ech?.startsWith?.('cloudflare-ech.com'))n['ech-opts']={enable:true,'query-server-name':'cloudflare-ech.com'}
 else if(n.tls&&p['ech-opts']?.enable===true)n['ech-opts']={enable:true,'query-server-name':String(p['ech-opts']['query-server-name']||n.servername)}
 if(Array.isArray(p.alpn)&&p.alpn.some(Boolean))n.alpn=p.alpn.filter(Boolean)
 if(n.network==='ws')n['ws-opts']={path:String(p['ws-opts']?.path||'/'),headers:{Host:String(p['ws-opts']?.headers?.Host||n.servername)}}
 return {n,label:String(p.name||p.server+':'+p.port).slice(0,80)}
 })
}
const domain='123.xiaofubaobao.ccwu.cc'
let echCache='',validUntil=0
async function echConfig(){
 if(echCache&&Date.now()<validUntil)return echCache
 const r=await fetch('https://dns.alidns.com/resolve?name='+domain+'&type=65',{redirect:'error',signal:AbortSignal.timeout(5500)})
 const record=(await r.json()).Answer?.find(v=>v.type===65&&v.data.includes('ech="'))
 const value=record?.data.match(/ech="([A-Za-z0-9+/=]+)"/)?.[1]
 if(!value)throw Error('ECH unavailable')
 echCache=value;validUntil=Date.now()+Math.min(300,Number(record.TTL)||60)*1000
 return value
}
async function secureFetch(u,signal){
 let ech
 try{ech=await echConfig()}catch{}
 if(!ech)return fetch(u,{redirect:'manual',headers:{'User-Agent':'v2rayN/7.0'},signal})
 return new Promise((ok,no)=>{
 const child=cp.execFile(path.join(__dirname,'subscription.exe'),[],{windowsHide:true,timeout:18000,maxBuffer:3100000,signal},(err,out)=>{
 if(err){validUntil=0;no(Object.assign(Error(),{cause:{code:err.code===5?'CERT_INVALID':'ECH_FAILED'}}));return}
 try{const x=JSON.parse(out);ok(new Response([204,205,304].includes(x.status)?null:Buffer.from(x.body,'base64'),{status:x.status,headers:{location:x.location,'subscription-userinfo':x.usage}}))}catch(e){no(e)}
 })
 child.stdin.on('error',()=>{});child.stdin.end(JSON.stringify({url:u.href,ech}))
 })
}

async function download(u){
 const signal=AbortSignal.timeout(20000)
 for(let n=0;n<=3;n++){
 const r=await secureFetch(u,signal)
 if([301,302,303,307,308].includes(r.status)){
 await r.body?.cancel()
 const to=new URL(r.headers.get('location')||'',u)
 if(to.origin!==u.origin||to.username||to.password)fail('订阅跳转到了其他网站，已停止。请从新后台重新复制订阅。')
 u=to;continue
 }
 if(!r.ok){
 await r.body?.cancel()
 if([401,403].includes(r.status))fail('后台拒绝访问（HTTP '+r.status+'），请确认订阅仍有效或从后台下载文件。')
 if(r.status===429)fail('请求过于频繁，请稍后再试。')
 if(r.status>=500)throw Object.assign(Error(),{status:r.status})
 fail('订阅地址无法访问（HTTP '+r.status+'），请重新复制链接。')
 }
 let chunks=[],len=0
 if(r.body)for await(let part of r.body){len+=part.length;if(len>2000000)fail('订阅超过 2 MB，请缩小文件。');chunks.push(part)}
 return [Buffer.concat(chunks).toString().trim(),r.headers]
 }
 fail('订阅多次跳转，请重新复制后台提供的自适应订阅。')
}
async function load(s){
 s=s.trim().replace(/[\u200b-\u200d\ufeff]/g,'')
 if(!s)fail('请粘贴订阅链接，或选择本地订阅文件。')
 let info={},body=s
 const match=s.match(/^\[.*?\]\((https:\/\/[^\s]+)\)$/i)
 if(match)s=match[1]
 if(/^https:\/\//i.test(s)){
 let u
 try{u=new URL(s.replace(/&amp;/g,'&'))}catch{fail('链接不完整，请复制完整的 HTTPS 订阅。')}
 if(u.origin!=='https://123.xiaofubaobao.ccwu.cc'||!/^\/sub\/?$/.test(u.pathname)||!u.searchParams.get('token')||u.username||u.password)fail('请使用原后台的自适应订阅链接，或直接导入 VLESS 文件。')
 s=u.href
 for(let i=0;i<2;i++){
 try{
 let [text,h]=await download(u);body=text
 for(let m of (h.get('subscription-userinfo')||'').matchAll(/(upload|download|total|expire)=(\d+)/g))info[m[1]]=+m[2]
 break
 }catch(e){
 if(e.safe)throw e
 let c=e.cause?.code
 if(/CERT|SSL|TLS/.test(c||''))fail('HTTPS 证书校验失败，请检查系统时间与网络。')
 if(!i){phase='订阅请求未成功，正在重试';await wait(900);continue}
 if(c==='ECH_FAILED')fail('新后台的 ECH 安全连接失败，请检查网络或使用文件导入。')
 if(e.status)fail('后台暂时不可用（HTTP '+e.status+'），已重试一次。')
 if(c==='ENOTFOUND'||c==='EAI_AGAIN')fail('无法解析订阅域名，请检查 DNS 或更换网络。')
 if(e.name==='TimeoutError'||c==='UND_ERR_CONNECT_TIMEOUT')fail('订阅请求超时，已重试。可用浏览器下载后选择文件导入。')
 fail('无法连接订阅后台，已重试。请检查网络或导入本地文件。')
 }
 }
 }
 if(!body)fail('后台返回空内容，请检查订阅有效期。')
 if(/^(<!doctype html|<html|<head)/i.test(body))fail('收到网页而非订阅，请在后台复制自适应订阅，检查链接是否已过期。')
 let a
 try{a=parse(body)}catch{fail('订阅配置格式错误，请使用原始 Base64、VLESS 或 Clash YAML。')}
if(a.some(({n})=>n.server==='127.0.0.1'&&n.port===1234))fail('后台返回优选生成器错误占位符，请检查订阅源。')
 if(a.some(({n})=>n.servername===domain&&n.tls)){
 try{let config=await echConfig();for(let {n} of a)if(n.servername===domain&&n.tls)n['ech-opts']={enable:true,config}}catch{log('ECH 将由内核查询')}
 }
 a.sort((x,y)=>Number(y.n.servername===domain)-Number(x.n.servername===domain))
 const base=a.find(({n})=>n.servername===domain&&n.network==='ws'&&n.tls&&n['ws-opts'].headers.Host===domain)
 if(base&&s.startsWith('https://')&&!a.some(({n})=>n.server===domain&&n.port===443)){
  a.unshift({n:{...base.n,server:domain,port:443},label:'新后台域名 · 443（本机补充）'})
 }
 a.forEach(({n},i)=>n.name='XF'+i)
 if(!a.length)fail('没有可用的 VLESS WS / TCP 节点')
 nodes=a;usage=info;source=s;selected=0;report='';delays={};log('已导入 '+a.length+' 个节点')
}
function port(){return new Promise((ok,no)=>{let s=net.createServer().on('error',no).listen(0,host,()=>{let p=s.address().port;s.close(()=>ok(p))})})}
function config(r,k,m,i){
 let names=nodes.map(x=>x.n.name),choice=i===-1?'Auto':i===-2?'Fallback':names[i]
 let rules=['IP-CIDR,127.0.0.0/8,DIRECT,no-resolve','IP-CIDR,10.0.0.0/8,DIRECT,no-resolve','IP-CIDR,192.168.0.0/16,DIRECT,no-resolve','IP-CIDR,172.16.0.0/12,DIRECT,no-resolve','DOMAIN-SUFFIX,cn,DIRECT','MATCH,Route']
 return {'mixed-port':r.port,'bind-address':host,'allow-lan':false,'external-controller':host+':'+r.ctl,secret:r.secret,mode:m,'log-level':'warning',proxies:nodes.map(x=>x.n),'proxy-groups':[{name:'Route',type:'select',proxies:[choice,...['Auto','Fallback',...names].filter(v=>v!==choice)]},...['Auto','Fallback'].map((name,j)=>({name,type:j?'fallback':'url-test',url:target,interval:300,proxies:names}))],rules,profile:{'store-selected':false},...(k==='tun'?{tun:{enable:true,stack:'mixed','auto-route':true,'auto-detect-interface':true,'dns-hijack':['any:53']},dns:{enable:true,'enhanced-mode':'fake-ip',nameserver:['223.5.5.5','1.1.1.1']}}:{})}
}
async function api(r,url,body){
 let res=await fetch('http://'+host+':'+r.ctl+url,{headers:{Authorization:'Bearer '+r.secret,'Content-Type':'application/json'},signal:AbortSignal.timeout(8500),...(body?{method:'PUT',body:JSON.stringify(body)}:{})})
 if(!res.ok)throw Error('api')
 return res.status===204?{}:res.json()
}
async function stop(){
 let r=run;if(!r)return
 run=null
 if(r.guard&&r.guard.exitCode===null){
 r.guard.stdin.end('q')
 await Promise.race([new Promise(ok=>r.guard.once('exit',ok)),wait(4500)])
 }
 if(r.core.exitCode===null)r.core.kill()
 log('已停止内核')
}
async function start(k,m,i,nic){
 let r={port:await port(),ctl:await port(),secret:token()}
 let core=r.core=cp.spawn(exe,['-d',home,'-f','-'],{windowsHide:true})
 run=r
 core.on('error',()=>log('无法打开 mihomo.exe'));core.stdin.on('error',()=>{})
 for(let s of [core.stdout,core.stderr])s.on('data',d=>{if(/level=(error|fatal)/i.test(d.toString())&&/tun listener|start tun|tun device/i.test(d.toString()))r.tunError=true;if(/level=(error|fatal)/i.test(d.toString()))log('内核报告错误，请检查节点配置和运行权限')})
 const cfg=config(r,k,m,i)
 if(i>=0)cfg['proxy-groups']=[{name:'Route',type:'select',proxies:cfg.proxies.map(p=>p.name).sort((a,b)=>Number(b==='XF'+i)-Number(a==='XF'+i))}]
 if(nic)cfg['interface-name']=nic
 core.stdin.end(JSON.stringify(cfg))
 core.on('exit',()=>{if(run===r){run=null;log('内核意外停止')}})
 for(let j=0;j<45;j++){try{r.version=(await api(r,'/version')).version;break}catch{if(core.exitCode!==null)break;await wait(100)}}
 if(!r.version)fail('内核启动失败，请检查配置或 TUN 权限')
 if(m==='global')await api(r,'/proxies/GLOBAL',{name:'Route'})
 return r
}
async function guard(r,sys){
 let g=r.guard=cp.spawn('powershell.exe',['-NoProfile','-NonInteractive','-File',path.join(__dirname,'guard.ps1'),process.pid+'',r.core.pid+'',r.port+'',...(sys?['-System']:[])],{windowsHide:true})
 g.stdin.on('error',()=>{});g.stderr.resume()
 let ready=await new Promise(ok=>{let t=setTimeout(()=>ok(false),8000);g.on('error',()=>ok(false));g.once('exit',()=>{clearTimeout(t);ok(false);if(run===r){r.core.kill();run=null;log('代理看护已退出')}});g.stdout.on('data',d=>{if(d.toString().includes('READY')){clearTimeout(t);ok(true)}})})
 if(!ready)fail('看护启动失败，请关闭已有系统代理或 PAC，并检查 PowerShell 脚本权限')
}

async function verifyProxy(r){
 for(const url of [target,'https://www.cloudflare.com/cdn-cgi/trace']){
  const ok=await new Promise(resolve=>cp.execFile('curl.exe',['--noproxy','','--proxy','http://127.0.0.1:'+r.port,'--max-time','9','-s','-o','NUL','-w','%{http_code}',url],{windowsHide:true,timeout:11000},(err,out)=>resolve(!err&&out.trim()===(url===target?'204':'200'))))
  if(ok)return true
 }
 return false
}

async function delay(r,n){
 for(const address of [target,'https://www.cloudflare.com/cdn-cgi/trace']){
  if(run!==r)return 0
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
 let result=cp.spawnSync('powershell.exe',['-NoProfile','-NonInteractive','-Command','if(!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){exit 1}'],{windowsHide:true,timeout:6000})
 if(result.status!==0)fail('整机接管需要管理员权限。请右键以管理员身份运行小付 VPN，或选择日常上网。')
 }
}
async function action(b){
 if(b.a==='stop')return stop()
 if(run?.since&&b.a!=='test')fail('请先断开，再调整设置')
 if(b.a==='load')return load(b.s||source)
 if(b.a==='clear'){nodes=[];usage={};source='';selected=0;report='';delays={};return}
 if(['system','tun','local'].includes(b.kind))kind=b.kind
 if(['rule','global','direct'].includes(b.mode))mode=b.mode
 if(Number.isInteger(b.i)&&b.i>=-2&&b.i<nodes.length)selected=b.i
 if(b.a==='set')return
 if(!nodes.length)fail('请先在账号页导入订阅')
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
    while(j<nodes.length&&run===r){
     let i=j++,n='XF'+i
     let t=await delay(r,n)
     if(t){await wait(450);let next=await delay(r,n);t=next?Math.round((t+next)/2):0}
     delays[i]=t
     if(t)hits.push(i)
     phase='直连筛选 · '+(++done)+' / '+nodes.length
    }
   }))
   if(run!==r)fail('检测内核已退出，请重试。')
   if(hits.length)selected=hits.sort((x,y)=>delays[x]-delays[y])[0]
   report=nic+' · '+hits.length+' / '+nodes.length+' 条通过两次检测。'+(hits.length?'已选中平均延迟最低的线路，连接前请关闭其他 TUN。':'没有稳定线路，建议换网络或联系节点服务方。')
   log(report)
  }finally{await stop()}
  return
 }
 if(b.a==='test'){
 report=''
 let temp=!run
 try{let r=run||await start('local','rule',selected)
 let j=0;await Promise.all(Array.from({length:6},async()=>{while(j<nodes.length){let i=j++;delays[i]=await delay(r,'XF'+i)}}));log('延迟测试完成')}finally{if(temp)await stop()}return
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
  await wait(900)
  if(r.tunError||run!==r||!(await api(r,'/configs')).tun?.enable)fail('虚拟网卡启动失败，请检查管理员权限或改用日常上网。')
  if(mode!=='direct'&&!await verifyProxy(r))fail('线路预检通过，但开启 TUN 后检测失败。已停止接管，请改用日常上网。')
 }
 phase='正在设置网络';if(kind!=='tun')await guard(r,kind==='system')
 if(run!==r)fail('内核已停止')
 r.since=Date.now();log('已连接 Mihomo '+r.version)
 }catch(e){await stop();throw e}
}
async function state(){
 let r=run,stats={},current=''
 if(r?.since)try{stats=await api(r,'/connections');let p=(await api(r,'/proxies')).proxies;current=p[p.Route.now]?.now||p.Route.now}catch{}
 return {phase,report,names:nodes.map(x=>x.label),usage,selected,mode,kind,logs,delays,busy,since:r?.since,port:r?.since?r.port:0,up:stats.uploadTotal||0,down:stats.downloadTotal||0,current:nodes[+current.slice(2)]?.label,refresh:source.startsWith('https://')}
}
const server=http.createServer(async(req,res)=>{
 res.setHeader('Cache-Control','no-store');res.setHeader('X-Frame-Options','DENY');res.setHeader('Referrer-Policy','no-referrer')
 if('http://'+req.headers.host!==origin)return res.writeHead(403).end()
 if(req.method==='GET'&&['/cat.ico','/favicon.ico','/cat.png'].includes(req.url)){
  const png=req.url==='/cat.png'
  res.setHeader('Content-Type',png?'image/png':'image/x-icon')
  return res.end(fs.readFileSync(path.join(__dirname,png?'cat.png':'cat.ico')))
 }
 if(req.url==='/'&&req.method==='GET'){res.setHeader('Content-Type','text/html;charset=utf-8');return res.end(fs.readFileSync('index.html','utf8').replace('<title>小付 VPN</title>',process.argv.includes('--import-stdin')?'<title>小付 VPN · 123 新后台</title>':'<title>小付 VPN</title>'))}
 if(req.method!=='POST'||req.headers.origin!==origin||req.headers['x-key']!==key)return res.writeHead(403).end()
 try{
 closing=false;last=Date.now();let data='';req.setEncoding('utf8');for await(const c of req){data+=c;if(data.length>2000000)fail('内容过长')}
 let b=JSON.parse(data)
 if(b.a==='close'){closing=true;return res.end()}if(b.a!=='state'){if(busy)fail('请等待当前操作完成');busy=true;phase=({load:"正在读取订阅",stop:"正在恢复网络",test:"正在测试延迟"})[b.a]||"";try{await action(b)}finally{busy=false;phase=""}}
 res.end(JSON.stringify(await state()))
 }catch(e){res.end(JSON.stringify({error:e.safe?e.message:'操作失败，请检查订阅格式、权限和网络'}))}
})
async function quit(){await stop();process.exit()}
if(require.main===module){
 server.listen(process.argv.includes('--import-stdin')?0:17964,host,async()=>{
 if(process.argv.includes('--import-stdin')){let value='';for await(const c of process.stdin)value+=c;try{await load(value);console.log('Imported',nodes.length);if(process.argv.includes('--screen-lines')){busy=true;action({a:'physical'}).then(()=>console.log('Passed',Object.values(delays).filter(Boolean).length)).catch(e=>{report=e.safe?e.message:'筛选未完成';console.log('Failed')}).finally(()=>{busy=false;phase=''})}}catch(e){log(e.safe?e.message:'导入失败');console.log('Import failed')}value='';last=Date.now()}
 origin='http://'+host+':'+server.address().port
 let edge=path.join(process.env['ProgramFiles(x86)'],'Microsoft','Edge','Application','msedge.exe')
 cp.spawn(edge,['--app='+origin+'/#'+key,'--window-size=824,746','--disable-background-timer-throttling','--user-data-dir='+path.join(home,'window')],{stdio:'ignore',detached:true}).unref()
 console.log('小付 VPN 已启动，请保持此窗口开启。关闭客户端后自动退出。')
 setInterval(()=>{if(!busy&&(closing||Date.now()-last>90000))quit()},2000)
 })
 server.on('error',()=>{console.error('请先关闭已打开的小付 VPN');process.exit(1)})
 process.on('SIGINT',quit);process.on('SIGTERM',quit)
}
module.exports={load,start,guard,stop,api,state,action,config}





