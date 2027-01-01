'use strict'
const path=require('node:path')
const unknown='未识别应用'
function validApp(name){
 return typeof name==='string'&&/^[\p{L}\p{N}_(). +\-]{1,90}\.exe$/iu.test(name)&&name===name.trim()&&!name.startsWith('.')
}
const fs=require('node:fs')
const ledger=path.join(process.env.LOCALAPPDATA,'XiaoFuVPN','quota.json')
let plans={},dirty=false,lastWrite=0
try{plans=JSON.parse(fs.readFileSync(ledger,'utf8'))}catch{}
function flush(force=true){
 if(!dirty||!force&&Date.now()-lastWrite<15000)return
 try{
  fs.writeFileSync(ledger+'.tmp',JSON.stringify(plans))
  fs.renameSync(ledger+'.tmp',ledger)
  dirty=false;lastWrite=Date.now()
 }catch{if(force)throw Object.assign(Error('本机用量保存失败，请检查磁盘空间。'),{safe:true})}
}
function calibrate(id,{total,used,day}={}){
 if(!Number.isFinite(total)||total<=0||!Number.isFinite(used)||used<0||!Number.isInteger(day)||day<1||day>31)
  throw Object.assign(Error('请输入正确的月额度、已用量及重置日。'),{safe:true})
 plans[id]={total,used,day,at:Date.now()};dirty=true;flush()
}
function removePlan(id){delete plans[id];dirty=true;flush(false)}
function balance(id,now=new Date()){
 const plan=plans[id]
 if(!plan)return null
 const reset=m=>new Date(now.getFullYear(),m,Math.min(plan.day,new Date(now.getFullYear(),m+1,0).getDate()))
 const month=now.getMonth()-(now<reset(now.getMonth())?1:0)
 if(plan.at<reset(month)){plan.used=0;plan.at=+reset(month);dirty=true;flush(false)}
 return {...plan,next:+reset(month+1)}
}
function appName(meta){
 const basename=path.win32.basename(String(meta?.process||meta?.processPath||''))
 return validApp(basename)?basename.toLowerCase():unknown
}
function track(core,snapshot){
 const meter=core.traffic??={seen:new Map(),apps:new Map(),minutes:new Map(),direct:0,proxy:0,tx:0,rx:0}
 const seen=new Map()
 const stamp=Math.floor(Date.now()/1000)
 for(const [k] of meter.minutes)if(k<=stamp-60||k>stamp)meter.minutes.delete(k)
 if(!meter.minutes.has(stamp))meter.minutes.set(stamp,new Map())
 const section=meter.minutes.get(stamp)
 for(const item of snapshot.connections||[]){
  if(!item.id)continue
  const up=Number(item.upload)||0,down=Number(item.download)||0
  const prior=meter.seen.get(item.id)
  const tx=Math.max(0,up-(prior?.up||0)),rx=Math.max(0,down-(prior?.down||0))
  seen.set(item.id,{up,down})
  if(!tx&&!rx)continue
  if(item.chains?.includes('DIRECT')){meter.direct+=tx+rx;continue}
  const nameOnCore=item.chains?.find(v=>/^XF\d+$/.test(v))
  if(!nameOnCore)continue
  const id=core.quotaIds?.[Number(nameOnCore.slice(2))]
  if(id&&balance(id)){plans[id].used+=(tx+rx)/1e9;dirty=true}
  if(rx>0&&core.activeName&&item.chains.includes(core.activeName))core.lastGood=Date.now()
  meter.proxy+=tx+rx;meter.tx+=tx;meter.rx+=rx
  const name=appName(item.metadata)
  const app=meter.apps.get(name)||{name,up:0,down:0}
  app.up+=tx;app.down+=rx
  meter.apps.set(name,app)
  section.set(name,(section.get(name)||0)+tx+rx)
 }
 flush(false)
 meter.seen=seen
 const recent=new Map()
 for(const sample of meter.minutes.values())for(const [name,bytes] of sample)recent.set(name,(recent.get(name)||0)+bytes)
 const active=[...recent].sort((a,b)=>b[1]-a[1])[0]
 const top=[...meter.apps.values()].sort((a,b)=>(b.up+b.down)-(a.up+a.down)).slice(0,8)
 return {direct:meter.direct,proxy:meter.proxy,up:meter.tx,down:meter.rx,top,recent:active?{name:active[0],bytes:active[1]}:null}
}
module.exports={track,balance,calibrate,removePlan,flush}
