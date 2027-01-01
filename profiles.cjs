'use strict'
const {parse,LIMIT}=require('./nodes.cjs'),cp=require('node:child_process'),path=require('node:path')
const wait=n=>new Promise(r=>setTimeout(r,n))
function fail(s){throw Object.assign(Error(s),{safe:true})}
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

async function download(u,cancel,legacy){
 const signal=cancel?AbortSignal.any([cancel,AbortSignal.timeout(20000)]):AbortSignal.timeout(20000)
 for(let n=0;n<=3;n++){
 const r=legacy?await secureFetch(u,signal):await fetch(u,{signal,redirect:'manual',headers:{'User-Agent':'clash.meta/1.19.35'}})
 if([301,302,303,307,308].includes(r.status)){
 await r.body?.cancel()
 const to=new URL(r.headers.get('location')||'',u)
 if(to.origin!==u.origin||to.username||to.password)fail('订阅跳转到其他网站，已停止。请使用最终订阅地址，或下载后选择文件。')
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
 fail('订阅多次跳转，请重新复制订阅地址。')
}
function wireguard(text,filename){
 const net=require('node:net'),fields=Object.create(null)
 let section=''
 const invalid=()=>fail('WireGuard 配置不完整或字段无效，请检查地址、端口和密钥。')
 for(const raw of text.split('\n')){
  const line=raw.replace(/[#;].*$/,'').trim()
  if(!line)continue
  if(/^\[interface\]$/i.test(line)&&!section){section='interface';continue}
  if(/^\[peer\]$/i.test(line)){
   if(section!=='interface')fail('请导入只有一个 Peer 的 WireGuard 客户端配置。')
   section='peer';continue
  }
  const m=/^(\w+)\s*=\s*(.+)$/.exec(line)
  if(!section||!m)invalid()
  const k=m[1].toLowerCase(),v=m[2].trim()
  if(['preup','postup','predown','postdown'].includes(k))fail('为保障安全，请移除配置中的脚本命令。')
  const keys=section==='interface'?['address','dns','mtu','privatekey','listenport','table','fwmark','saveconfig']:['publickey','presharedkey','endpoint','allowedips','persistentkeepalive']
  if(!keys.includes(k))fail('此文件含有不支持的 WireGuard 扩展参数。')
  if(fields[k]&&!['address','dns','allowedips'].includes(k))invalid()
  fields[k]=fields[k]?fields[k]+','+v:v
 }
 const items=k=>(fields[k]||'').split(/\s*,\s*/).filter(Boolean)
 const key=k=>{
  const v=fields[k]
  if(!/^[\w+/]{43}=$/.test(v)||Buffer.from(v,'base64').toString('base64')!==v||/^A+=/.test(v))invalid()
  return v
 }
 const endpoint=/^(?:\[([:\da-f.]+)\]|([a-z0-9.-]+)):(\d{1,5})$/i.exec(fields.endpoint||'')
 if(!endpoint||endpoint[1]&&!net.isIPv6(endpoint[1])||!+endpoint[3]||+endpoint[3]>65535)invalid()
 const n={type:'wireguard',name:'XF0',server:endpoint[1]||endpoint[2],port:+endpoint[3],udp:true,
  'private-key':key('privatekey'),'public-key':key('publickey')}
 if(fields.presharedkey)n['pre-shared-key']=key('presharedkey')
 const allowed=items('allowedips')
 if(!allowed.includes('0.0.0.0/0'))fail('此配置仅允许部分目的地或仅支持 IPv6。请选择含 0.0.0.0/0 的全隧道配置。')
 for(const addr of items('address')){
  const [ip,prefix,extra]=addr.split('/'),family=net.isIP(ip),field=family===4?'ip':'ipv6'
  if(!family||extra!==undefined||prefix!==undefined&&(!/^\d+$/.test(prefix)||+prefix>(family===4?32:128)))invalid()
  if(family===6&&!allowed.includes('::/0'))continue
  if(n[field])fail('每个协议族仅支持一个 WireGuard 接口地址。')
  n[field]=ip
 }
 if(!n.ip)invalid()
 for(const [k,name,min] of [['mtu','mtu',576],['persistentkeepalive','persistent-keepalive',0]]){
  if(!fields[k])continue
  if(!/^\d+$/.test(fields[k])||+fields[k]<min||+fields[k]>65535)invalid()
  n[name]=+fields[k]
 }
 const dns=items('dns').filter(ip=>net.isIPv4(ip)||n.ipv6&&net.isIPv6(ip))
 if(dns.length){n.dns=dns;n['remote-dns-resolve']=true}
 const label=path.basename(filename||'','.conf').replace(/[^\p{L}\p{N} ._-]/gu,'').trim().slice(0,40)||'WireGuard'
 return {nodes:[{label,n}],usage:{},rules:[],updated:Date.now(),wg:true}
}
async function receive(s,cancel,filename){
 s=s.trim().replace(/[\u200b-\u200d\ufeff]/g,'')
 if(!s)fail('请粘贴订阅链接，或选择本地订阅文件。')
 if(Buffer.byteLength(s)>2000000)fail('订阅超过 2 MB，请缩小文件。')
 if(/^\s*\[interface\]\s*(?:[#;].*)?$/im.test(s)||/\.conf$/i.test(filename||'')&&!/^(https:|proxies:|[{\[]|[a-z0-9]+:\/\/)/i.test(s))return wireguard(s,filename)
 let info={},body=s,pilot=false,legacy=false
 const match=s.match(/^\[.*?\]\((https:\/\/[^\s]+)\)$/i)
 if(match)s=match[1]
 if(/^http:\/\//i.test(s))fail('在线订阅需要 HTTPS。请使用安全链接，或选择本地文件。')
 if(/^https:\/\//i.test(s)){
 if(/[\s\\]/.test(s))fail('请一次粘贴一条完整的 HTTPS 订阅地址。')
 let u
 try{u=new URL(s)}catch{fail('链接不完整，请复制完整的 HTTPS 订阅。')}
 pilot=u.origin==='https://tv1x1ezy.pages.dev'&&/^\/sub\/[A-Za-z0-9._~%=-]{8,2048}\/?$/.test(u.pathname)
 legacy=u.origin==='https://'+domain&&/^\/sub\/?$/.test(u.pathname)&&u.searchParams.has('token')
 if(u.username||u.password)fail('请使用不带用户名和密码的 HTTPS 订阅链接。')
 u.hash=''
 if(pilot)u.searchParams.set('target','clash')
 s=u.href
 for(let i=0;i<2;i++){
 try{
 let [text,h]=await download(u,cancel,legacy);body=text
 for(let m of (h.get('subscription-userinfo')||'').matchAll(/(upload|download|total|expire)=(\d+)/g))info[m[1]]=+m[2]
 break
 }catch(e){
 if(cancel?.aborted)fail('操作已取消');if(e.safe)throw e
 let c=e.cause?.code
 if(/CERT|SSL|TLS/.test(c||''))fail('HTTPS 证书校验失败，请检查系统时间与网络。')
 if(!i){await wait(900);continue}
 if(c==='ECH_FAILED')fail('订阅的 ECH 安全连接失败，请检查网络或使用文件导入。')
 if(e.status)fail('后台暂时不可用（HTTP '+e.status+'），已重试一次。')
 if(c==='ENOTFOUND'||c==='EAI_AGAIN')fail('无法解析订阅域名，请检查 DNS 或更换网络。')
 if(e.name==='TimeoutError'||c==='UND_ERR_CONNECT_TIMEOUT')fail('订阅请求超时，已重试。可用浏览器下载后选择文件导入。')
 fail('无法连接订阅后台，已重试。请检查网络或导入本地文件。')
 }
 }
 }
 if(!body)fail('后台返回空内容，请检查订阅有效期。')
 if(/^(<!doctype html|<html|<head)/i.test(body))fail('收到网页而非订阅，请在后台复制自适应订阅，检查链接是否已过期。')
 let a,doc,skipped,truncated
 try{({list:a,doc,skipped,truncated}=parse(body,legacy?domain:null))}catch{fail('订阅格式错误，请使用 Clash YAML、Base64 或节点分享链接。')}
 if(!a.length){
  if(doc['proxy-providers'])fail('这份配置仅引用了远程节点列表，请使用包含节点的订阅地址。')
  fail((skipped?'发现 '+skipped+' 条线路，协议或参数暂不支持。':'未找到可用节点，请确认复制的是订阅链接。')+'支持 VLESS（含 Reality）、Trojan、VMess 和 SS。')
 }
 if(legacy){
 if(a.some(({n})=>n.server==='127.0.0.1'&&n.port===1234))fail('后台返回优选生成器错误占位符，请检查订阅源。')
 if(a.some(({n})=>n.servername===domain&&n.tls)){
 try{let config=await echConfig();for(let {n} of a)if(n.servername===domain&&n.tls)n['ech-opts']={enable:true,config}}catch{}
 }
 a.sort((x,y)=>Number(y.n.servername===domain)-Number(x.n.servername===domain))
 const base=a.find(({n})=>n.servername===domain&&n.network==='ws'&&n.tls&&n['ws-opts'].headers.Host===domain)
 if(base&&a.length<LIMIT&&!a.some(({n})=>n.server===domain&&n.port===443)){
  a.unshift({n:{...base.n,server:domain,port:443},label:'原订阅域名 · 443（本机补充）'})
 }
 }
 a.forEach(({n},i)=>n.name='XF'+i)
 const rules=[]
 if(pilot&&Array.isArray(doc.rules)){
  for(const rule of doc.rules.slice(0,500)){
   if(typeof rule!=='string')continue
   const match=/^(GEOSITE|GEOIP|DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD|IP-CIDR|IP-CIDR6),([A-Za-z0-9._:/-]{1,240}),(CFPilot|DIRECT|REJECT)(,no-resolve)?$/.exec(rule)
   if(match)rules.push(rule.replace(',CFPilot',',Route'))
   else if(/^MATCH,(CFPilot|DIRECT|REJECT)$/.test(rule)){rules.push(rule.replace(',CFPilot',',Route'));break}
  }
 }
 if(!rules.at(-1)?.startsWith('MATCH,'))rules.length=0
 return {nodes:a,usage:info,source:s,rules,skipped,truncated,updated:Date.now()}
}

module.exports={receive}

