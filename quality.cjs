'use strict'
function summarize(samples){
 const a=samples.filter(v=>v>0)
 const sorted=a.slice().sort((a,b)=>a-b)
 const count=a.length
 const median=count?Math.round((sorted[(count-1)>>1]+sorted[count>>1])/2):0
 const jitter=count<2?null:Math.round(a.slice(1).reduce((sum,v,i)=>sum+Math.abs(v-a[i]),0)/(count-1))
 return {median,jitter,failed:samples.length-count,total:samples.length}
}
function best(stats,current=-1){
 const indices=Object.keys(stats).map(Number).filter(i=>stats[i].median>0)
 if(!indices.length)return -1
 // Compare latency and jitter among the nodes with the fewest failed probes.
 const misses=Math.min(...indices.map(i=>stats[i].failed))
 const tier=indices.filter(i=>stats[i].failed===misses)
 const cost=i=>stats[i].median+(stats[i].jitter??0)*0.75
 const winner=tier.sort((a,b)=>cost(a)-cost(b))[0]
 return tier.includes(current)&&cost(current)<=cost(winner)+10?current:winner
}
module.exports={summarize,best}
