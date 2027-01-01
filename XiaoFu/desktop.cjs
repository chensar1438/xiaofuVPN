'use strict'
const cp=require('node:child_process'),path=require('node:path')
let pending,request,controller
const windows=new Set()
function watch(res){
 res.writeHead(200,{'Content-Type':'text/plain;charset=utf-8'})
 res.flushHeaders()
 windows.add(res)
 res.on('close',()=>windows.delete(res))
}
function focusWindow(){
 for(const res of windows){
  if(res.destroyed||res.writableEnded)continue
  res.end('focus')
  return true
 }
 return false
}
async function closeWindows(){
 for(const res of windows)res.end('quit')
 await new Promise(ok=>cp.execFile(path.join(__dirname,'CloseWindow.exe'),[],{windowsHide:true,timeout:4000},()=>ok()))
}
function release(){
 controller?.abort()
 if(pending){pending.stdin.end();pending=null}
}
const ready=()=>pending?.exitCode===null
async function authorize(signal){
 if(ready())return
 if(!request){
  controller=new AbortController()
  request=promptAdmin(controller.signal).finally(()=>{request=null;controller=null})
 }
 const cancel=()=>controller?.abort()
 signal?.addEventListener('abort',cancel,{once:true})
 if(signal?.aborted)cancel()
 try{await request}finally{signal?.removeEventListener('abort',cancel)}
}
async function promptAdmin(signal){
 const child=cp.spawn(path.join(__dirname,'TunBridge.exe'),[],{windowsHide:true})
 child.stdin.on('error',()=>{})
 child.stderr.resume()
 await new Promise((resolve,reject)=>{
  let settled=false,ready=''
  const abort=()=>finish('已取消 TUN 授权。')
  const timer=setTimeout(()=>finish('等待 Windows 授权超时，请重试。'),90000)
  function finish(error){
   if(settled)return
   settled=true;clearTimeout(timer);signal?.removeEventListener('abort',abort)
   child.stdout.off('data',read)
   if(error){child.stdin.end();reject(Object.assign(Error(error),{safe:true}))}
   else{pending=child;resolve()}
  }
  function read(d){ready+=d.toString();if(ready.trim()==='READY')finish()}
  child.stdout.on('data',read)
  child.on('error',()=>finish('无法打开 TunBridge.exe，请检查程序是否完整。'))
  child.once('exit',code=>{
   if(pending===child)pending=null
   finish(code===1223?'已取消管理员授权，保留原连接方式。':'TUN 辅助程序启动失败，请检查程序完整性及 Windows 权限。')
  })
  signal?.addEventListener('abort',abort,{once:true})
  if(signal?.aborted)abort()
 })
}
async function take(signal){
 await authorize(signal)
 const child=pending;pending=null
 if(!child)throw Object.assign(Error('授权已过期，请重新连接。'),{safe:true})
 return child
}
module.exports={ready,focusWindow,authorize,take,release,watch,closeWindows}
