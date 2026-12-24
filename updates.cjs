'use strict'
const fs=require('node:fs'),path=require('node:path')
const DAY=24*60*60*1000
const repository='chensar1438/xiaofuVPN'
const githubFeed='https://api.github.com/repos/'+repository+'/releases/latest'
function version(s){
 const m=/^v?(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$/.exec(String(s).trim())
 if(!m)throw Error('version')
 return 'v'+m.slice(1).join('.')
}
function newer(a,b){
 const left=version(a).slice(1).split('.').map(Number),right=version(b).slice(1).split('.').map(Number)
 for(let i=0;i<3;i++)if(left[i]!==right[i])return left[i]>right[i]
 return false
}
function sourceOf(value){
 if(value===githubFeed)return new URL(githubFeed)
 const url=new URL(value)
 if(url.href.length>512||url.protocol!=='https:'||url.username||url.password||url.search||url.hash||!url.pathname.endsWith('/latest.json'))throw Error('source')
 return url
}
function releaseNotice(release){
 if(release?.draft!==false||release.prerelease!==false||!Array.isArray(release.assets))throw Error('release')
 const tag=version(release.tag_name)
 if(tag!==release.tag_name)throw Error('tag')
 const name='XiaoFuVPN-Windows-x64-'+tag+'.zip'
 const asset=release.assets.find(item=>item?.name===name&&item.state==='uploaded')
 const hash=/^sha256:([0-9a-f]{64})$/i.exec(asset?.digest)
 if(!hash||!asset.size)throw Error('asset')
 return {product:'XiaoFuVPN',platform:'windows-x64',version:tag,notes:release.body,file:asset.browser_download_url,sha256:hash[1]}
}
function parseNotice(info,feed){
 if(!info||typeof info.file!=='string'||info.product!=='XiaoFuVPN'||info.platform!=='windows-x64')throw Error('product')
 const tag=version(info.version)
 const download=new URL(info.file,feed)
 const file='XiaoFuVPN-Windows-x64-'+tag+'.zip'
 const expected=feed.href===githubFeed?'https://github.com/'+repository+'/releases/download/'+tag+'/'+file:new URL('./'+file,feed).href
 if(download.href!==expected)throw Error('url')
 if(!/^[\da-f]{64}$/i.test(info.sha256))throw Error('digest')
 return {version:tag,notes:String(info.notes||'').slice(0,1000),url:download.href,sha256:info.sha256.toUpperCase()}
}
function create(home,folder=__dirname){
 const current=version(fs.readFileSync(path.join(folder,'VERSION'),'utf8'))
 const cacheFile=path.join(home,'update-state.json')
 const bundledFile=path.join(folder,'update-source.json')
 let cache={},feed,inflight,message='',retry=0
 function read(file){try{return JSON.parse(fs.readFileSync(file,'utf8').replace(/^\uFEFF/,''))}catch{return {}}}
 const bundle=read(bundledFile)
 cache=read(cacheFile)||{}
 const config=bundle?.url||cache.url||githubFeed
 try{if(config)feed=sourceOf(config)}catch{message='更新地址无效，请检查发布配置。'}
 if(cache.url!==feed?.href)cache={enabled:cache.enabled!==false}
 if(feed)cache.url=feed.href
 function save(record){
  const tmp=cacheFile+'.'+process.pid+'.tmp'
  fs.writeFileSync(tmp,JSON.stringify(record),{encoding:'utf8',mode:0o600})
  fs.renameSync(tmp,cacheFile)
  cache=record
 }
 function state(){
  const result={current,official:feed?.href===githubFeed,locked:!!bundle?.url,success:cache.success||0,feed:feed?.href||'',configured:!!feed,enabled:cache.enabled!==false,checking:!!inflight,last:cache.last||0,message}
  if(feed&&cache.notice)try{
   const item=parseNotice(cache.notice,feed)
   if(newer(item.version,current)){
    result.available=item
    result.show=cache.ignored!==item.version
   }
  }catch{}
  return result
 }
 async function check(manual=false){
  if(!feed){if(manual)message='请先设置发布者提供的更新地址。';return}
  if(inflight)return inflight
  const now=Date.now()
  if(!manual&&(cache.enabled===false||now<retry||now-Number(cache.last||0)<DAY&&now>=cache.last))return
  if(manual&&now-(cache.last||0)<15000&&now>=cache.last){if(cache.ignored)save({...cache,ignored:''});message='刚刚已检查，稍后可再次刷新。';return}
  message='';retry=now+DAY
  inflight=(async()=>{
   const address=feed
   try{
    save({...cache,last:now})
    const limit=address.href===githubFeed?131072:16384
    const response=await fetch(address,{redirect:'error',signal:AbortSignal.timeout(8500),headers:{Accept:'application/json','Cache-Control':'no-cache','User-Agent':'XiaoFuVPN-Update'}})
    if(!response.ok||Number(response.headers.get('content-length'))>limit){await response.body?.cancel();throw Error('response')}
    const chunks=[];let length=0
    for await(const part of response.body){length+=part.length;if(length>limit)throw Error('length');chunks.push(part)}
    const raw=JSON.parse(Buffer.concat(chunks).toString('utf8').replace(/^\uFEFF/,''))
    const item=parseNotice(address.href===githubFeed?releaseNotice(raw):raw,address)
    if(feed!==address)return
    save({...cache,last:now,success:Date.now(),notice:{...item,product:'XiaoFuVPN',platform:'windows-x64',file:item.url},ignored:manual?'':cache.ignored})
    message=newer(item.version,current)?'发现新版本 '+item.version:'当前已是最新版本。'
   }catch{message='更新检查失败，请确认更新地址和网络。'}
  })().finally(()=>{inflight=null})
  return inflight
 }
 async function action(b){
  if(b.a==='releaseCheck')return check(true)
  if(b.a==='releaseAuto'){save({...cache,enabled:!!b.enabled});return}
  if(b.a==='releaseSkip'){
   const v=state().available?.version
   if(v&&v===b.version)save({...cache,ignored:v})
   return
  }
  if(b.a==='releaseSource'){
   if(inflight)return
   let next
   try{next=sourceOf(b.url===''?githubFeed:String(b.url||'').trim())}catch{message='请填写官方 GitHub 地址或以 /latest.json 结尾的 HTTPS 地址。';return}
   if(bundle?.url&&next.href!==feed?.href){message='请使用随安装包指定的更新地址。';return}
   if(next.href!==feed?.href){save({url:next.href,enabled:cache.enabled!==false});feed=next;retry=0}
   return check(true)
  }
 }
 return {state,check,action}
}
module.exports={create,version,newer,parseNotice,sourceOf,githubFeed}
