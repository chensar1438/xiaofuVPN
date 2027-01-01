'use strict'
const fs=require('node:fs'),cp=require('node:child_process'),path=require('node:path')
const home=path.join(process.env.LOCALAPPDATA,'XiaoFuVPN')
const profileFile=path.join(home,'profile.dpapi')
function transform(direction,source){
 const program=String.raw`$ErrorActionPreference='Stop'
 Add-Type -AssemblyName System.Security
 $bytes=[Convert]::FromBase64String([Console]::In.ReadToEnd())
 $bytes=[Security.Cryptography.ProtectedData]::${direction}($bytes,[Text.Encoding]::UTF8.GetBytes('XiaoFuVPN/v1'),[Security.Cryptography.DataProtectionScope]::CurrentUser)
 [Console]::Out.Write([Convert]::ToBase64String($bytes))`
 return new Promise((resolve,reject)=>{
  const p=cp.execFile('powershell.exe',['-NoProfile','-NonInteractive','-Command',program],{windowsHide:true,timeout:12000,maxBuffer:12*1024*1024},(err,out)=>{
   if(err||!out)return reject(Error('DPAPI'))
   resolve(Buffer.from(out.trim(),'base64'))
  })
  p.stdin.on('error',()=>{})
  p.stdin.end(source.toString('base64'))
 })
}
async function save(profile,file=profileFile){
 const encrypted=await transform('Protect',Buffer.from(JSON.stringify(profile)))
 const tmp=file+'.'+process.pid+'.tmp'
 fs.mkdirSync(home,{recursive:true})
 fs.writeFileSync(tmp,encrypted)
 fs.renameSync(tmp,file)
}
async function read(file=profileFile){
 if(!fs.existsSync(file))return null
 return JSON.parse((await transform('Unprotect',fs.readFileSync(file))).toString('utf8'))
}
function forget(file=profileFile){fs.rmSync(file,{force:true})}
module.exports={save,read,forget,exists:()=>fs.existsSync(profileFile)}

