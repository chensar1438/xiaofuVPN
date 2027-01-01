'use strict'
const net=require('node:net'),dns=require('node:dns').promises,cp=require('node:child_process')
const path=require('node:path'),os=require('node:os')
const fake=ip=>/^198\.(18|19)\./.test(ip)
const messages={
 fake:'节点域名返回了虚拟 IP。请退出 Elephant 等代理，等网络恢复后再试。',
 dns:'无法解析节点域名。请检查 DNS，或在订阅页更新线路。',
 reality:'Reality 认证失败。请更新订阅，检查系统时间。若全部线路仍失败，请向服务商确认订阅是否支持 Mihomo。',
 cert:'HTTPS 证书校验失败。请检查系统时间和证书信任设置。',
 refused:'节点拒绝连接。请更新订阅并确认节点端口仍可用。',
 timeout:'连接超时。请先退出其他代理，再检查当前网络能否访问节点。',
 missing:'未找到 Windows 自带的 curl.exe，无法校验 HTTPS 转发。',
 tls:'HTTPS 握手中断。请检查其他代理是否已退出，并确认订阅仍有效。',
 reset:'连接被重置。请检查网络和订阅状态。',
 http:'检测网站返回了非预期状态，未能确认 HTTPS 转发。',
 generic:'本地代理没有完成 HTTPS 请求，请检查网络和订阅状态。'
}
// Retain only error categories, never raw core output (it may contain private endpoints).
function observe(r,chunk){
 if(!r.errors)return
 for(const line of chunk.toString().split(/\r?\n/)){
  if(!/level=(warning|error|fatal)/i.test(line))continue
  if(/reality.*(?:authentication failed|verification failed|invalid public key)/i.test(line))r.errors.add('reality')
  if(/no such host|dns resolve failed|resolve (?:ip|host).*fail|lookup .+ (?:failed|timeout)|no ip address/i.test(line))r.errors.add('dns')
  if(/x509:|certificate verify failed/i.test(line))r.errors.add('cert')
  if(/connection refused|actively refused/i.test(line))r.errors.add('refused')
  if(/deadline exceeded|timed? ?out/i.test(line))r.errors.add('timeout')
  if(/reset by peer|forcibly closed/i.test(line))r.errors.add('reset')
  if(/\b198\.1[89]\.\d+\.\d+:\d+/.test(line))r.errors.add('fake')
 }
}
function reason(r){
 for(const code of ['missing','fake','reality','dns','cert','refused','reset','timeout','tls','http']){
  if(r.errors?.has(code))return messages[code]
 }
 return messages.generic
}
async function probe(r,direct,signal,check){
 r.errors=new Set()
 const checks=[['https://www.gstatic.com/generate_204','204'],['https://www.cloudflare.com/cdn-cgi/trace','200'],['https://cp.cloudflare.com/generate_204','204']]
 const exe=path.join(process.env.SystemRoot||'C:\\Windows','System32','curl.exe')
 for(const [url,expected] of checks){
  check()
  const args=['-q',...(direct?['--noproxy','*']:['--noproxy','','--proxy','http://127.0.0.1:'+r.port]),'--max-time','9','-s','-o','NUL','-w','%{http_code}',url]
  const {code,status}=await new Promise(ok=>cp.execFile(exe,args,{windowsHide:true,timeout:11000,signal},(err,out)=>ok({code:err?.code||0,status:out.trim()})))
  check()
  if(!code&&status===expected){r.errors=null;return true}
  r.errors.add(({ENOENT:'missing',28:'timeout',35:'tls',60:'cert',6:'dns',56:'reset'})[code]||(!code?'http':'generic'))
  if(r.errors.has('missing')||r.errors.has('reality')||r.errors.has('fake'))break
 }
 return false
}
async function adapterDNS(signal){
 const ps="$a=@(Get-NetAdapter -Physical | Where-Object Status -eq Up); if($a.Count -eq 1){(Get-DnsClientServerAddress -InterfaceIndex $a[0].ifIndex -AddressFamily IPv4).ServerAddresses; (Get-NetIPAddress -InterfaceIndex $a[0].ifIndex -AddressFamily IPv4 | Select-Object -First 1).IPAddress}"
 const values=await new Promise(ok=>cp.execFile('powershell.exe',['-NoProfile','-NonInteractive','-Command',ps],{windowsHide:true,timeout:6500,signal},(err,out)=>ok(err?[]:out.trim().split(/\s+/))))
 const local=values.pop(),servers=values.filter(ip=>net.isIPv4(ip)&&!fake(ip)&&!/^127\./.test(ip))
 if(!servers.length||!net.isIPv4(local)||!Object.values(os.networkInterfaces()).flat().some(x=>x.address===local&&!x.internal))return null
 const resolver=new dns.Resolver({timeout:2200,tries:1})
 resolver.setLocalAddress(local);resolver.setServers(servers)
 return resolver
}
// Only replace synthetic DNS answers in the in-memory core configuration. Keep SNI and Reality credentials intact.
async function fixDNS(cfg,index,signal,log){
 const selected=cfg.proxies[index]
 const group=selected?[selected]:cfg.proxies
 const domains=[...new Set(group.map(p=>p.server).filter(s=>!net.isIP(s)))]
 if(!domains.length)return
 let resolver
 const replacements=new Map()
 async function examine(name){
  if(signal?.aborted)return
  let timer
  const answers=await Promise.race([dns.lookup(name,{family:4,all:true}).catch(()=>[]),new Promise(ok=>{timer=setTimeout(()=>ok([]),2500)})]).finally(()=>clearTimeout(timer))
  if(!answers.some(a=>fake(a.address)))return
  const normal=answers.find(a=>!fake(a.address))
  if(normal){replacements.set(name,normal.address);return}
  resolver??=adapterDNS(signal).catch(()=>null)
  const local=await resolver
  const ips=local&&!signal?.aborted?await local.resolve4(name).catch(()=>[]):[]
  const real=ips.find(ip=>net.isIPv4(ip)&&!fake(ip)&&!/^(0|10|127|169\.254|172\.(1[6-9]|2\d|3[01])|192\.168)\./.test(ip))
  replacements.set(name,real)
 }
 let pos=0
 await Promise.all(Array.from({length:Math.min(6,domains.length)},async()=>{while(pos<domains.length)await examine(domains[pos++])}))
 if(!replacements.size)return
 if([...replacements.values()].some(ip=>!ip))throw Object.assign(Error(messages.fake),{safe:true})
 cfg.proxies=cfg.proxies.map(p=>replacements.has(p.server)?{...p,server:replacements.get(p.server)}:p)
 log('发现虚拟 IP，已为本次连接修正域名解析，共 '+replacements.size+' 个节点域名。')
}
module.exports={observe,probe,reason,fixDNS}
