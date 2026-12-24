'use strict'
const path=require('node:path')
const unknown='未识别应用'
function validApp(name){
 return typeof name==='string'&&/^[\p{L}\p{N}_(). +\-]{1,90}\.exe$/iu.test(name)&&name===name.trim()&&!name.startsWith('.')
}
function cleanList(list){
 if(!Array.isArray(list))return []
 return [...new Set(list.filter(validApp).map(name=>name.toLowerCase()))].slice(0,50)
}
function routeRules(rules,applications){
 const direct=cleanList(applications)
 if(!direct.length)return rules
 const entries=direct.map(name=>'PROCESS-NAME,'+name+',DIRECT')
 // Keep the subscription's leading block rules in effect.
 const insertion=rules.findIndex(line=>!/,REJECT(?:,no-resolve)?$/.test(line))
 if(insertion<0)return rules
 return rules.slice(0,insertion).concat(entries,rules.slice(insertion))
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
  if(!item.chains?.some(v=>/^XF\d+$/.test(v)))continue
  if(rx>0&&core.activeName&&item.chains.includes(core.activeName))core.lastGood=Date.now()
  meter.proxy+=tx+rx;meter.tx+=tx;meter.rx+=rx
  const name=appName(item.metadata)
  const app=meter.apps.get(name)||{name,up:0,down:0}
  app.up+=tx;app.down+=rx
  meter.apps.set(name,app)
  section.set(name,(section.get(name)||0)+tx+rx)
 }
 meter.seen=seen
 const recent=new Map()
 for(const sample of meter.minutes.values())for(const [name,bytes] of sample)recent.set(name,(recent.get(name)||0)+bytes)
 const active=[...recent].sort((a,b)=>b[1]-a[1])[0]
 const top=[...meter.apps.values()].sort((a,b)=>(b.up+b.down)-(a.up+a.down)).slice(0,8)
 return {direct:meter.direct,proxy:meter.proxy,up:meter.tx,down:meter.rx,top,recent:active?{name:active[0],bytes:active[1]}:null}
}
module.exports={track,validApp,cleanList,routeRules}
