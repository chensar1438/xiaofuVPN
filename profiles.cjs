'use strict'
const Y=require('yaml'),cp=require('node:child_process'),path=require('node:path')
const wait=n=>new Promise(r=>setTimeout(r,n))
function fail(s){throw Object.assign(Error(s),{safe:true})}
function parse(s){
 s=s.trim()
 if(/^[\w+/=_\s-]+$/.test(s))s=Buffer.from(s,'base64').toString().trim()
 let a=[],doc={}
 if(/^proxies:/m.test(s)||s.startsWith('{')){doc=Y.parse(s,{maxAliasCount:20});a=doc.proxies||[]}
 else for(const l of s.split(/\s+/))if(/^(vless|trojan):\/\//.test(l)){
 try{let u=new URL(l),q=u.searchParams
 if(q.get('security')==='reality'||q.get('flow'))continue
 a.push({ech:q.get('ech'),alpn:q.get('alpn')?.split(','),name:decodeURIComponent(u.hash.slice(1)),server:u.hostname.replace(/^\[|\]$/g,''),port:+u.port||443,type:u.protocol.slice(0,-1),uuid:u.username,password:decodeURIComponent(u.username),network:q.get('type')||'tcp',tls:u.protocol==='trojan:'||q.get('security')==='tls',servername:q.get('sni')||q.get('host')||u.hostname,'client-fingerprint':q.get('fp')||'chrome','ws-opts':{path:q.get('path')||'/',headers:{Host:q.get('host')||u.hostname}}})}catch{}
 }
 const list=a.filter(p=>((p?.type==='vless'&&/^[a-f0-9]{32}$/i.test(String(p.uuid).replaceAll('-',''))&&!p.flow)||(p?.type==='trojan'&&typeof p.password==='string'&&p.password))&&typeof p.server==='string'&&+p.port>0&&+p.port<=65535&&['ws','tcp'].includes(p.network||'tcp')&&!p['reality-opts']).slice(0,100).map((p,i)=>{
 let n={name:'XF'+i,type:p.type,...(p.type==='trojan'?{password:p.password}:{uuid:p.uuid}),server:p.server,port:+p.port,network:p.network||'tcp',tls:p.type==='trojan'||p.tls===true,udp:true,servername:String(p.servername||p.sni||p.server),'client-fingerprint':String(p['client-fingerprint']||'chrome')}
 if(n.tls&&n.servername===domain)n['ech-opts']={enable:true,'query-server-name':domain}
 else if(n.tls&&p.ech?.startsWith?.('cloudflare-ech.com'))n['ech-opts']={enable:true,'query-server-name':'cloudflare-ech.com'}
 else if(n.tls&&p['ech-opts']?.enable===true)n['ech-opts']={enable:true,'query-server-name':String(p['ech-opts']['query-server-name']||n.servername)}
 if(n['ech-opts'])delete n['client-fingerprint']
 if(Array.isArray(p.alpn)&&p.alpn.some(Boolean))n.alpn=p.alpn.filter(Boolean)
 if(n.network==='ws')n['ws-opts']={path:String(p['ws-opts']?.path||'/'),headers:{Host:String(p['ws-opts']?.headers?.Host||n.servername)}}
 return {n,label:String(p.name||p.server+':'+p.port).replace(/[\u0000-\u001f]/g,'').slice(0,80)}
 })
 return {list,doc}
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

async function download(u,cancel){
 const signal=cancel?AbortSignal.any([cancel,AbortSignal.timeout(20000)]):AbortSignal.timeout(20000)
 for(let n=0;n<=3;n++){
 const r=u.hostname===domain?await secureFetch(u,signal):await fetch(u,{signal,redirect:'manual',headers:{'User-Agent':'clash.meta/1.19.35'}})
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
async function receive(s,cancel){
 s=s.trim().replace(/[\u200b-\u200d\ufeff]/g,'')
 if(!s)fail('请粘贴订阅链接，或选择本地订阅文件。')
 let info={},body=s
 const match=s.match(/^\[.*?\]\((https:\/\/[^\s]+)\)$/i)
 if(match)s=match[1]
 if(/^https:\/\//i.test(s)){
 let u
 try{u=new URL(s.replace(/&amp;/g,'&'))}catch{fail('链接不完整，请复制完整的 HTTPS 订阅。')}
 const pilot=u.origin==='https://tv1x1ezy.pages.dev'&&/^\/sub\/[A-Za-z0-9._~%=-]{8,2048}\/?$/.test(u.pathname)
 const old=u.origin==='https://'+domain&&/^\/sub\/?$/.test(u.pathname)&&u.searchParams.has('token')
 if((!pilot&&!old)||u.username||u.password)fail('请复制 CFPilot 面板里的自适应或 Clash 订阅地址，管理页链接不能导入。')
 if(pilot){u.searchParams.set('target','clash');u.hash=''}
 s=u.href
 for(let i=0;i<2;i++){
 try{
 let [text,h]=await download(u,cancel);body=text
 for(let m of (h.get('subscription-userinfo')||'').matchAll(/(upload|download|total|expire)=(\d+)/g))info[m[1]]=+m[2]
 break
 }catch(e){
 if(cancel?.aborted)fail('操作已取消');if(e.safe)throw e
 let c=e.cause?.code
 if(/CERT|SSL|TLS/.test(c||''))fail('HTTPS 证书校验失败，请检查系统时间与网络。')
 if(!i){await wait(900);continue}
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
 let a,doc
 try{({list:a,doc}=parse(body))}catch{fail('订阅配置格式错误，请使用原始 Base64、VLESS 或 Clash YAML。')}
if(a.some(({n})=>n.server==='127.0.0.1'&&n.port===1234))fail('后台返回优选生成器错误占位符，请检查订阅源。')
 if(a.some(({n})=>n.servername===domain&&n.tls)){
 try{let config=await echConfig();for(let {n} of a)if(n.servername===domain&&n.tls)n['ech-opts']={enable:true,config}}catch{}
 }
 a.sort((x,y)=>Number(y.n.servername===domain)-Number(x.n.servername===domain))
 const base=a.find(({n})=>n.servername===domain&&n.network==='ws'&&n.tls&&n['ws-opts'].headers.Host===domain)
 if(base&&s.startsWith('https://')&&!a.some(({n})=>n.server===domain&&n.port===443)){
  a.unshift({n:{...base.n,server:domain,port:443},label:'新后台域名 · 443（本机补充）'})
 }
 a.forEach(({n},i)=>n.name='XF'+i)
 if(!a.length)fail('没有可用的 VLESS 或 Trojan WS / TCP 线路')
 const rules=[]
 if(Array.isArray(doc.rules)){
  for(const rule of doc.rules.slice(0,500)){
   if(typeof rule!=='string')continue
   const match=/^(GEOSITE|GEOIP|DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD|IP-CIDR|IP-CIDR6),([A-Za-z0-9._:/-]{1,240}),(CFPilot|DIRECT|REJECT)(,no-resolve)?$/.exec(rule)
   if(match)rules.push(rule.replace(',CFPilot',',Route'))
   else if(/^MATCH,(CFPilot|DIRECT|REJECT)$/.test(rule)){rules.push(rule.replace(',CFPilot',',Route'));break}
  }
 }
 if(!rules.at(-1)?.startsWith('MATCH,'))rules.length=0
 return {nodes:a,usage:info,source:s,rules,updated:Date.now()}
}

module.exports={receive}

