'use strict'
const fs=require('node:fs'),path=require('node:path'),cp=require('node:child_process')
const {createHash}=require('node:crypto')
const {once}=require('node:events')
const {Readable,Transform}=require('node:stream')
const {pipeline}=require('node:stream/promises')
const max=200*1024*1024

function installer(release,tag){
 const name='XiaoFuVPN-Windows-x64-'+tag+'-Setup.exe'
 const url='https://github.com/chensar1438/xiaofuVPN/releases/download/'+tag+'/'+name
 const asset=release.assets?.find(x=>x.name===name&&x.state==='uploaded')
 const digest=/^sha256:([a-f0-9]{64})$/i.exec(asset?.digest)
 if(!release.draft&&!release.prerelease&&release.tag_name===tag&&asset?.browser_download_url===url&&
    Number.isSafeInteger(asset.size)&&asset.size>0&&asset.size<=max&&digest)
  return {url,size:asset.size,sha256:digest[1].toUpperCase()}
}

async function download(asset,file,progress){
 const signal=AbortSignal.timeout(300000)
 let url=new URL(asset.url),response
 for(let hop=0;hop<4;hop++){
  if(url.protocol!=='https:'||url.username||url.password||url.port||
    !['github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'].includes(url.hostname))throw Error('host')
  response=await fetch(url,{redirect:'manual',signal})
  if(response.status===200)break
  await response.body?.cancel()
  if(![301,302,303,307,308].includes(response.status))throw Error('http')
  url=new URL(response.headers.get('location'),url)
 }
 if(response.status!==200||!response.body)throw Error('download')
 let size=0
 const hash=createHash('sha256')
 await pipeline(Readable.fromWeb(response.body),new Transform({
  transform(chunk,encoding,done){
   size+=chunk.length
   if(size>asset.size||size>max)return done(Error('length'))
   hash.update(chunk)
   progress(Math.floor(size/asset.size*100))
   done(null,chunk)
  }
 }),fs.createWriteStream(file,{flags:'wx'}),{signal})
 if(size!==asset.size||hash.digest('hex').toUpperCase()!==asset.sha256)throw Error('checksum')
}

async function handoff(file,sha256,home){
 const helper=path.join(home,'Update-'+require('node:crypto').randomUUID()+'.exe')
 fs.copyFileSync(path.join(__dirname,'Update.exe'),helper,fs.constants.COPYFILE_EXCL)
 const child=cp.spawn(helper,[String(process.pid),path.basename(file),sha256,__dirname],{
  cwd:home,windowsHide:true,detached:true,stdio:['ignore','pipe','ignore']
 })
 const timer=setTimeout(()=>child.kill(),20000)
 try{
  const [chunk]=await Promise.race([once(child.stdout,'data'),once(child,'exit'),once(child,'error')])
  if(String(chunk).trim()!=='READY')throw Error('handoff')
  child.stdout.destroy()
  child.unref()
 }finally{clearTimeout(timer)}
}
module.exports={installer,download,handoff}
