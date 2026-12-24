'use strict'
function summarize(samples){
 const a=samples.filter(v=>v>0)
 const sorted=a.slice().sort((a,b)=>a-b)
 const count=a.length
 const median=count?Math.round((sorted[(count-1)>>1]+sorted[count>>1])/2):0
 const jitter=count<2?null:Math.round(a.slice(1).reduce((sum,v,i)=>sum+Math.abs(v-a[i]),0)/(count-1))
 return {median,jitter,failed:samples.length-count,total:samples.length}
}
function best(stats,speeds,current=-1){
 const indices=Object.keys(stats).map(Number).filter(i=>stats[i].median>0)
 if(!indices.length)return -1
 // Prefer the most reliable tier, then trade a small delay difference for speed.
 const misses=Math.min(...indices.map(i=>stats[i].failed))
 const tier=indices.filter(i=>stats[i].failed===misses)
 const rates=tier.map(i=>speeds[i]?.mbps||0)
 const max=Math.max(...rates)
 function cost(i){
  const rate=speeds[i]?.mbps
  const penalty=!max?0:speeds[i]?.error?50:rate?40*(1-Math.sqrt(rate/max)):20
  return stats[i].median+(stats[i].jitter??0)*0.75+penalty
 }
 const winner=tier.sort((a,b)=>cost(a)-cost(b))[0]
 return tier.includes(current)&&cost(current)<=cost(winner)+10?current:winner
}
module.exports={summarize,best}
