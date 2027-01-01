'use strict'
const fs=require('node:fs'),os=require('node:os'),path=require('node:path'),crypto=require('node:crypto')
const assert=require('node:assert/strict')
const upgrade=require('../XiaoFu/upgrade.cjs')
const updates=require('../XiaoFu/updates.cjs')
const home=fs.mkdtempSync(path.join(os.tmpdir(),'xf-upgrade-'))
const tag='v9.9.9'
const content=Buffer.from('synthetic fixture')
const hash=crypto.createHash('sha256').update(content).digest('hex')
const assets=['.zip','-Setup.exe'].map(ext=>{
 const name='XiaoFuVPN-Windows-x64-'+tag+ext
 return {name,state:'uploaded',size:content.length,digest:'sha256:'+hash,browser_download_url:'https://github.com/chensar1438/xiaofuVPN/releases/download/'+tag+'/'+name}
})
const release={draft:false,prerelease:false,tag_name:tag,assets}
let served=content,launched=0
global.fetch=async url=>{
 if(String(url)===updates.githubFeed)return Response.json(release)
 assert.equal(String(url),assets[1].browser_download_url)
 return new Response(served)
}
upgrade.handoff=async file=>{
 assert.deepEqual(fs.readFileSync(file),content)
 launched++
}
async function test(){
 const client=updates.create(home)
 await client.check()
 assert(client.state().available.setup&&client.state().show)
 await client.action({a:'releaseSkip',version:tag})
 assert(!client.state().show)
 await client.check(true)
 assert(client.state().show)
 await assert.rejects(client.install('v9.9.8'))
 served=Buffer.alloc(content.length)
 await assert.rejects(client.install(tag))
 served=Buffer.alloc(content.length+1)
 await assert.rejects(client.install(tag))
 served=content
 const link=assets[1].browser_download_url
 assets[1].browser_download_url='https://example.invalid/test.exe'
 await assert.rejects(client.install(tag))
 assets[1].browser_download_url=link
 assert.equal(launched,0)
 await client.install(tag)
 assert.equal(launched,1)
 assert.equal(client.state().progress,100)
 console.log('PASS: official setup, skip, recheck, stale tag, checksum, size, untrusted URL, progress, handoff')
}
test().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{
 if(path.dirname(home)===os.tmpdir()&&path.basename(home).startsWith('xf-upgrade-'))fs.rmSync(home,{recursive:true,force:true})
})
