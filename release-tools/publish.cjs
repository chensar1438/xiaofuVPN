'use strict'
const fs=require('node:fs'),path=require('node:path'),cp=require('node:child_process')
const {createHash}=require('node:crypto')
const {createInterface}=require('node:readline/promises')
const {stdin:input,stdout:output}=require('node:process')
const root=__dirname
const client=fs.existsSync(path.join(root,'XiaoFu','VERSION'))?path.join(root,'XiaoFu'):path.resolve(root,'..')
const update=require(path.join(client,'updates.cjs'))
const store=path.join(root,'publish-settings.json')
const built=path.join(root,'site')
const allow=new Set(['小付VPN.exe','启动小付VPN.cmd','使用说明.txt','app.cjs','cat.ico','cat.png','CloseWindow.cs','CloseWindow.exe','connection.cjs','desktop.cjs','geoip.dat','geosite.dat','Go-LICENSE.txt','guard.ps1','health.cjs','index.html','Launcher.cs','mihomo.exe','nodes.cjs','profiles.cjs','quality.cjs','subscription.exe','subscription.go','traffic.cjs','TunBridge.cs','TunBridge.exe','updates.cjs','check.cjs','Update.exe','Update.cs','upgrade.cjs','vault.cjs','VERSION'])
const read=file=>JSON.parse(fs.readFileSync(file,'utf8').replace(/^\uFEFF/,''))
const json=(file,data)=>fs.writeFileSync(file,JSON.stringify(data,null,2)+'\n')
function unpackedVersion(dir){return update.version(fs.readFileSync(path.join(dir,'VERSION'),'utf8'))}
function copyClient(tmpDir,versionFeed){
 const appdir=path.join(tmpDir,'XiaoFu')
 fs.mkdirSync(appdir,{recursive:true})
 for(const file of allow){
  const from=path.join(client,file)
  if(fs.existsSync(from))fs.copyFileSync(from,path.join(appdir,file))
  else if(!/\.(?:go|cs)$/.test(file))throw Error('缺少程序文件 '+file)
 }
 for(const dep of ['yaml']){
  const target=path.join(appdir,'node_modules',dep)
  fs.mkdirSync(path.dirname(target),{recursive:true})
  fs.cpSync(path.join(client,'node_modules',dep),target,{recursive:true,filter:f=>!fs.lstatSync(f).isSymbolicLink()&&!/\.(?:dpapi|log|pem|db|env|key|zip|yaml|yml)$/i.test(f)})
 }
 if(versionFeed!==update.githubFeed)json(path.join(appdir,'update-source.json'),{url:versionFeed})
 return appdir
}
async function main(){
 const rl=createInterface({input,output})
 try{
  const local=unpackedVersion(client)
  const prior=fs.existsSync(store)?read(store).url:''
  const bundled=path.join(client,'update-source.json')
  const defaultFeed=fs.existsSync(bundled)?read(bundled).url:prior||update.githubFeed
  console.log('小付 VPN 发布助手  ·  '+local)
  console.log('默认使用 GitHub Releases。自建更新站可以输入 HTTPS 公告地址。')
  const line=process.argv.includes('--github')?update.githubFeed:(await rl.question(defaultFeed?'直接回车沿用 '+defaultFeed+'\n> ':'> ')).trim()
  const feed=update.sourceOf(line||defaultFeed)
  if(!feed.hostname||feed.href.length>512||feed.hostname.endsWith('.example.com')||['localhost','127.0.0.1','example.com'].includes(feed.hostname))throw Error('请填写实际的公开 HTTPS 公告地址。')
  const github=feed.href===update.githubFeed
  const notes=github?'':(await rl.question('本版更新内容，按回车确认\n> ')).trim().slice(0,1000)
  const file='XiaoFuVPN-Windows-x64-'+local+'.zip'
  const latest=path.join(built,'latest.json'),pack=path.join(built,file)
  if(fs.existsSync(pack)||!github&&fs.existsSync(latest)&&!update.newer(local,read(latest).version))throw Error('当前文件夹已经制作过该版本或更高版本。请换用更新的客户端目录。')
  fs.mkdirSync(built,{recursive:true})
  const tmp=fs.mkdtempSync(path.join(root,'build-'))
  try{
   const appdir=copyClient(tmp,feed.href)
   const out=path.join(tmp,file)
   const code='[IO.Compression.ZipFile]::CreateFromDirectory($env:XF_APP,$env:XF_ARCHIVE,[IO.Compression.CompressionLevel]::Optimal,$true)'
   const ps=path.join(process.env.SystemRoot,'System32','WindowsPowerShell','v1.0','powershell.exe')
   cp.execFileSync(ps,['-NoProfile','-NonInteractive','-Command',"$ErrorActionPreference='Stop'\nAdd-Type -AssemblyName System.IO.Compression.FileSystem\n"+code],{windowsHide:true,env:{...process.env,XF_APP:appdir,XF_ARCHIVE:out}})
   if(github){
    fs.renameSync(out,pack)
    json(store,{url:feed.href})
    console.log('客户端已生成：'+pack)
    console.log('在 GitHub 新建 '+local+' 的正式 Release，上传此 ZIP，填写更新说明并发布。')
    return
   }
   const sha256=createHash('sha256').update(fs.readFileSync(out)).digest('hex')
   const notice={product:'XiaoFuVPN',platform:'windows-x64',version:local,notes,file,sha256}
   update.parseNotice(notice,feed)
   json(path.join(tmp,'latest.json'),notice)
   fs.renameSync(out,pack)
   fs.renameSync(path.join(tmp,'latest.json'),latest)
   json(store,{url:feed.href})
   console.log('已制作好网站文件：'+built)
   console.log('先上传 '+file+'，再上传 latest.json。只上传 site 文件夹内的内容。')
   console.log('更新提醒地址：'+feed.href)
  }finally{fs.rmSync(tmp,{recursive:true,force:true})}
 }finally{rl.close()}
}
main().catch(e=>{console.error('制作失败。'+(e.code==='ERR_INVALID_URL'?'请填写 HTTPS 公告地址。':e.message));process.exitCode=1})