'use strict'
const freshness=30*60000
const autoPeriod=5*60000
const fallbackPeriod=2*60000

// A connection that has just stopped responding gets a small recovery scan.
// Back off if the physical network itself is unavailable.
function create({count,probe,rank,apply}){
 const order=Array.from({length:count},(_,i)=>i)
 let index=-1,cursor=0,failedRounds=0
 function accept(i){index=i;failedRounds=0;return index}
 async function select(i){
  if(i<0){failedRounds++;return -1}
  if(i!==index)await apply(i)
  return accept(i)
 }
 async function first(list){
  for(let pos=0;pos<list.length;pos+=3){
   const slice=list.slice(pos,pos+3)
   const times=await Promise.all(slice.map(i=>probe(i)))
   const found=times.findIndex(ms=>ms>0)
   if(found>=0)return slice[found]
  }
  return -1
 }
 async function initial(auto,cached){
  if(cached>=0&&await probe(cached)>0)return select(cached)
  return select(auto?await rank(order,index):await first(order))
 }
 async function refresh(auto,passive=false){
  const ok=index>=0&&(await probe(index)>0||await probe(index,true)>0)
  const others=order.filter(i=>i!==index)
  if(!ok){
   if(failedRounds||passive){
    const offset=cursor++*3%Math.max(1,others.length)
    const batch=others.slice(offset).concat(others.slice(0,offset)).slice(0,3)
    return select(await first(auto?batch:batch.sort((a,b)=>a-b)))
   }
   return select(auto?await rank(others,-1):await first(others))
  }
  failedRounds=0
  if(passive||!others.length)return index
  if(!auto){
   if(index>0){
    const preferred=cursor++%index
    if(await probe(preferred)>0)return select(preferred)
   }
   return index
  }
  const alternate=others[cursor++%others.length]
  if(await probe(alternate)>0){
   const winner=await rank([index,alternate],index)
   if(winner>=0)return select(winner)
  }
  return index
 }
 return {initial,refresh,accept,current:()=>index}
}
// Keep no destination details. Only repeated connection errors through the selected group can trigger probes.
function observe(r,chunk){
 if(!r.since||r.refreshing)return
 const now=Date.now()
 for(const line of String(chunk).split(/\r?\n/)){
  if(!/level=(warn|error)/i.test(line)||!/\bdial (?:Route|Auto|Fallback|XF\d+)\b/i.test(line))continue
  if(!/timeout|deadline exceeded|refused|reset by peer|unreachable|authentication failed|no such host|closed by the remote host/i.test(line))continue
  if(!r.failureStart||now-r.failureStart>30000){r.failureStart=now;r.failures=0}
  r.failures++
  if(r.failures>=2)r.problemAt=now
 }
}
function reset(r){
 r.failures=0;r.failureStart=0;r.problemAt=0;r.cooldown=Date.now()+20000
}
function due(r,passive,now=Date.now()){
 if(!passive)return now>=r.nextCheck
 if(now<(r.cooldown||0))return false
 return !!(r.problemAt&&now-r.problemAt<60000&&r.problemAt>(r.lastGood||0))
}
module.exports={create,observe,due,reset,autoPeriod,fallbackPeriod,freshness}
