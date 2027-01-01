'use strict'
const YAML = require('yaml')
const {isIP} = require('node:net')
const LIMIT = 100
const base64 = s => Buffer.from(s, 'base64').toString('utf8').trim()
const text = x => typeof x === 'string' ? x : ''
const scalar = x => typeof x === 'number' && Number.isFinite(x) ? String(x) : text(x)
const host = s => text(s).replace(/^\[|\]$/g, '')
const safeText = (s,max) => s && s.length <= max && !/[\x00-\x1f\x7f]/.test(s)
const validHost = s => isIP(s) || (s.length <= 253 && /^[a-z0-9_][a-z0-9_.-]*$/i.test(s))
const ciphers = new Set(['aes-128-gcm','aes-192-gcm','aes-256-gcm','chacha20-ietf-poly1305',
 'xchacha20-ietf-poly1305','aes-128-ctr','aes-192-ctr','aes-256-ctr','aes-128-cfb','aes-192-cfb',
 'aes-256-cfb','chacha20-ietf','2022-blake3-aes-128-gcm','2022-blake3-aes-256-gcm','2022-blake3-chacha20-poly1305'])

function shadowsocks(link){
 const [addr,remark=''] = link.slice(5).split('#',2)
 const [address,query] = addr.split('?',2)
 if(new URLSearchParams(query).get('plugin'))return
 // SIP002 encodes only the credentials. Older links encode credentials and address together.
 const raw = address.includes('@') ? address : base64(decodeURIComponent(address))
 const pos = raw.lastIndexOf('@')
 if(pos < 1)return
 const endpoint = new URL('ss://'+raw.slice(pos+1))
 let login = decodeURIComponent(raw.slice(0,pos))
 if(!login.includes(':'))login = base64(login)
 const sep = login.indexOf(':')
 if(sep<1 || endpoint.username || endpoint.password)return
 return {type:'ss',name:decodeURIComponent(remark),server:host(endpoint.hostname),port:endpoint.port,
  cipher:login.slice(0,sep),password:login.slice(sep+1)}
}

function share(link){
 if(/^ss:\/\//i.test(link))return shadowsocks(link)
 if(/^vmess:\/\//i.test(link)){
  const p = JSON.parse(base64(link.slice(8).split(/[?#]/,1)[0]))
  if(p.net==='tcp' && p.type && p.type!=='none')return
  if(p.tls && !['none','tls'].includes(p.tls))return
  return {type:'vmess',name:p.ps,server:p.add,port:p.port,uuid:p.id,alterId:p.aid||0,cipher:p.scy||'auto',
   tls:p.tls==='tls',network:p.net||'tcp',servername:p.sni||p.host||p.add,'client-fingerprint':p.fp,
   alpn:text(p.alpn).split(','),'ws-opts':{path:p.path,headers:{Host:p.host}},'grpc-opts':{'grpc-service-name':p.path}}
 }
 if(!/^(vless|trojan):\/\//i.test(link))return
 const u = new URL(link), q = u.searchParams, type = u.protocol.slice(0,-1)
 const security = q.get('security')|| (type==='trojan'?'tls':'none')
 if(!['none','tls','reality'].includes(security)||u.password||q.get('headerType')&&q.get('headerType')!=='none')return
 if(type==='vless' && q.get('encryption') && q.get('encryption')!=='none')return
 const server = host(u.hostname), user = decodeURIComponent(u.username)
 return {type,server,port:u.port||443,name:decodeURIComponent(u.hash.slice(1)),uuid:user,password:user,
  tls:security!=='none',network:q.get('type')||'tcp',servername:q.get('sni')||q.get('host')||server,
  'client-fingerprint':q.get('fp'),alpn:q.get('alpn')?.split(','),flow:q.get('flow'),ech:q.get('ech'),
  'reality-opts':security==='reality'?{'public-key':q.get('pbk'),'short-id':q.get('sid')||''}:undefined,
  'ws-opts':{path:q.get('path'),headers:{Host:q.get('host')}},'grpc-opts':{'grpc-service-name':q.get('serviceName')}}
}

function normalize(p,legacyHost){
 const type = text(p?.type).toLowerCase(), server = host(p?.server), port = Number(scalar(p?.port))
 if(!['vless','trojan','vmess','ss'].includes(type)||!validHost(server)||!Number.isInteger(port)||port<1||port>65535)return
 const n = {type,server,port,udp:p.udp!==false}
 if(type==='ss'||type==='trojan'){
  n.password = scalar(p.password)
  if(!safeText(n.password,4096))return
 }else{
  if(!/^(?:[a-f0-9]{32}|[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})$/i.test(text(p.uuid)))return
  n.uuid = p.uuid
 }
 if(type==='ss'){
  n.cipher = text(p.cipher).toLowerCase()
  if(!ciphers.has(n.cipher)||p.plugin||p['plugin-opts'])return
  return n
 }
 if(type==='vmess'){
  n.alterId = Number(p.alterId??p['alter-id']??0)
  n.cipher = text(p.cipher)||'auto'
  if(!Number.isSafeInteger(n.alterId)||n.alterId<0||n.alterId>65535||!['auto','aes-128-gcm','chacha20-poly1305','none','zero'].includes(n.cipher))return
 }
 n.network = p.network==='raw'?'tcp':p.network||'tcp'
 if(!['tcp','ws','grpc'].includes(n.network))return
 n.tls = type==='trojan'||p.tls===true||p.tls==='true'
 const sni = host(p.servername||p.sni||server)
 if(!validHost(sni))return
 if(type==='trojan')n.sni=sni
 else n.servername=sni
 if(n.tls){
  n['client-fingerprint']=text(p['client-fingerprint'])||'chrome'
  const alpn=Array.isArray(p.alpn)?p.alpn:text(p.alpn).split(',')
  const list=alpn.filter(v=>safeText(text(v),64)).slice(0,8)
  if(list.length)n.alpn=list
 }
 if(p.flow){
  if(type!=='vless'||!n.tls||n.network!=='tcp'||p.flow!=='xtls-rprx-vision')return
  n.flow=p.flow
 }
 const reality=p['reality-opts']
 if(reality){
  if(type!=='vless'||!n.tls)return
  const key=text(reality['public-key']),sid=scalar(reality['short-id']??'')
  if(!/^[A-Za-z0-9_-]{43}$/.test(key)||Buffer.from(key,'base64url').length!==32||!/^(?:[0-9a-f]{2}){0,8}$/i.test(sid))return
  n['reality-opts']={'public-key':key,'short-id':sid}
  // Preserve the provider's explicit Reality handshake setting. Omission uses Mihomo's default.
  const hybrid=reality['support-x25519mlkem768']
  if(typeof hybrid==='boolean')n['reality-opts']['support-x25519mlkem768']=hybrid
 }else if(n.tls){
  let query
  if(legacyHost&&sni===legacyHost)query=legacyHost
  else if(text(p.ech).startsWith('cloudflare-ech.com'))query='cloudflare-ech.com'
  else if(p['ech-opts']?.enable===true)query=text(p['ech-opts']['query-server-name'])||sni
  if(query && validHost(query)){
   n['ech-opts']={enable:true,'query-server-name':query}
   delete n['client-fingerprint']
  }
 }
 if(n.network==='ws'){
  const opts=p['ws-opts'], path=text(opts?.path)||'/', h=text(opts?.headers?.Host||opts?.headers?.host)||sni
  if(!safeText(path,4096)||!safeText(h,320))return
  n['ws-opts']={path,headers:{Host:h}}
 }
 if(n.network==='grpc'){
  const service=text(p['grpc-opts']?.['grpc-service-name'])
  if(service&&!safeText(service,1024))return
  n['grpc-opts']={'grpc-service-name':service}
 }
 return n
}

function displayName(p,n,index){
 const name=text(p.name).replace(/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g,'').trim()
 if(!name||/:\/\/|(?:token|secret|pass(?:word)?|sig(?:nature)?)=|[0-9a-f]{32}|[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}/i.test(name)
  ||[n.password,n.uuid].some(x=>x&&(name===x||x.length>=4&&name.includes(x))))return n.type.toUpperCase()+' 线路 '+(index+1)
 return name.slice(0,80)
}

function parse(body,legacyHost){
 let s=body.trim()
 if(/^[\w+/=\s-]+$/.test(s))s=base64(s)
 let doc={},skipped=0,truncated=0,list=[]
 function add(p){
  const n=normalize(p,legacyHost)
  if(!n){skipped++;return}
  if(list.length>=LIMIT){truncated++;return}
  list.push({n,label:displayName(p,n,list.length)})
 }
 if(/^\s*["']?proxies["']?\s*:/m.test(s)||/^[{[]/.test(s)){
  doc=YAML.parse(s,{maxAliasCount:20,logLevel:'silent',merge:true})||{}
  const entries=Array.isArray(doc)?doc:doc.proxies
  if(Array.isArray(entries))for(const p of entries)try{add(p)}catch{skipped++}
 }else{
  for(const line of s.split(/\r?\n/)){
   if(!/^[a-z][\w+.-]*:\/\//i.test(line.trim()))continue
   for(const part of line.trim().split(/\s+(?=[a-z][\w+.-]*:\/\/)/i))try{add(share(part))}catch{skipped++}
  }
 }
 return {list,doc,skipped,truncated}
}
module.exports={parse,LIMIT}

