'use strict'
// Run from the build directory. No live proxy, subscription endpoint or system proxy is used.
const fs=require('fs'),path=require('path'),assert=require('assert/strict'),os=require('os'),Module=require('module')
const root=process.cwd(),resolve=f=>path.join(root,f)
const temp=fs.mkdtempSync(path.join(os.tmpdir(),'XiaoFu-offline-'))
process.env.LOCALAPPDATA=temp
global.fetch=()=>{throw Error('Network not allowed in offline test')}
const code=f=>fs.readFileSync(resolve(f),'utf8')
const file=resolve('app.cjs')
const shim=new Module(file,module)
shim.filename=file
shim.paths=Module._nodeModulePaths(root)
shim._compile(code('app.cjs')+'\nmodule.exports.simulate=async function(index,eco,times){\n'+
" const before=nodes,counts=times.map(()=>0),r={life:new AbortController(),since:Date.now()};run=r;selected=index;economy=eco;lastRanking=0;samplesByNode={};manualDelays=null;job=new AbortController();\n"+
" nodes=times.map((a,i)=>({label:'n'+i}));api=async(r,url,body)=>{if(body)return {};const i=+url.match(/XF(\\d+)/)[1];return {delay:times[i][counts[i]++]||0}};\n"+
" try{if(index===0)await testDelays();else await prepareGroup(r,index)}catch(e){if(!e.safe)throw e}finally{nodes=before;job=null;run=null}\n"+
" return [r.autoIndex??r.fallbackIndex??-1,counts,samplesByNode,manualDelays]}", file)
const app=shim.exports
const traffic=require(resolve('traffic.cjs'))
const vault=require(resolve('vault.cjs'))
const {receive}=require(resolve('profiles.cjs'))
const {parse}=require(resolve('nodes.cjs'))
const yaml='proxies:\n  - {name: Example, type: trojan, server: example.invalid, port: 443, password: test-only}\n'
const key=n=>Buffer.alloc(32,n).toString('base64')
const conf='[Interface]\nAddress = 10.9.0.2/32\nPrivateKey = '+key(1)+'\nDNS = 1.1.1.1\n[Peer]\nPublicKey = '+key(2)+'\nEndpoint = 192.0.2.3:1234\nAllowedIPs = 0.0.0.0/0\n'
const act=(a,b)=>app.doJob({a,...b})
function markup(js,b){
 const mock=()=>({children:[],style:{},classList:{add(){}},value:'',append(...items){this.children.push(...items)},prepend(...items){this.children.unshift(...items)},setAttribute(){},removeAttribute(){},replaceChildren(...items){this.children=items}})
 const all={},getElementById=id=>all[id]??=mock()
 const context={location:{hash:'#unit'},sessionStorage:{},history:{replaceState(){}},Option:function(text,value){this.text=text;this.value=value},
 window:{addEventListener(){}},document:{createElement:mock,createElementNS:mock,getElementById,querySelectorAll:()=>[mock(),mock(),mock()],querySelector:mock,addEventListener(){}},
 fetch:()=>new Promise(()=>{}),setInterval(){}}
 const render=require('vm').runInNewContext(js+'\n;render',context)
 render(b)
 assert(!all.quotaText)
 assert.equal(all.partnerRow.hidden,false)
 assert.equal(all.cards.children.length,4)
 assert.equal(all.rule.checked,true)
 all.order.value='delay'
 render({...b,samplesByNode:{0:{median:80,total:3,jitter:2,failed:0},1:{median:23,total:3,jitter:1,failed:0}},delays:{0:80,1:23}})
 assert.equal(all.cards.children[2].children[0].title,b.names[1])
 render({...b,manualDelays:{0:{ms:10},1:{ms:30,backup:true}},completedDelayRuns:1})
 assert.equal(all.cards.children[2].children[0].title,b.names[0])
}
async function verify(){
 const html=code('index.html'),js=html.split('<script>')[1].split('</script>')[0]
 new Function(js)
 for(const f of fs.readdirSync(root).filter(f=>f.endsWith('.cjs')))new Function(code(f))
 const ids=[...html.matchAll(/id="([^"]+)"/g)].map(m=>m[1])
 assert.equal(ids.length,new Set(ids).size)
 for(const ref of js.matchAll(/(?:el|write)\('([\w-]+)'/g))assert(ids.includes(ref[1]))
 assert.equal(parse(yaml).list.length,1)
 assert.equal(parse(Buffer.from('trojan://example@example.invalid:443#demo').toString('base64')).list.length,1)
 await assert.rejects(receive(conf+'PostUp = ignore'))
 await assert.rejects(receive(conf.replace('0.0.0.0/0','10.0.0.0/8')))
 await app.load(yaml)
 const a=await app.state()
 assert.equal(a.names.length,1)
 await app.load(conf,'Offline.conf')
 let b=await app.state()
 assert.equal(b.profiles.length,2)
 assert.equal(b.kind,'tun')
 assert(!('quota' in b||'usage' in b))
 assert(!JSON.stringify(b).includes(key(1)))
 await act('partner',{id:a.profileId})
 await act('set',{i:-2})
 await act('fav',{i:0})
 await act('economy',{enabled:false})
 await act('switch',{id:a.profileId})
 assert.equal((await app.state()).names.length,1)
 assert(await app.restore())
 await act('switch',{id:b.profileId})
 b=await app.state()
 assert.equal(b.economy,false)
 assert.equal(b.names.length,2)
 assert.equal(b.favorites.length,1)
 assert.equal(b.selected,-2)
 markup(js,b)
 const cfg=app.config({},'tun','rule',-2)
 assert.deepEqual(cfg.proxies.map(p=>p.name),['XF0','XF1'])
 assert(cfg.rules.includes('GEOSITE,cn,DIRECT')&&cfg.rules.at(-1)==='MATCH,Route')
 assert.equal(cfg['proxy-groups'][0].proxies[0],'Fallback')
 delete cfg['external-controller']
 const checked=require('child_process').spawnSync(resolve('mihomo.exe'),['-d',path.join(temp,'XiaoFuVPN'),'-t','-f','-'],{input:JSON.stringify(cfg),windowsHide:true,timeout:15000})
 assert.equal(checked.status,0)
 const core={}
 const rows=['XF0','XF1','DIRECT'].map((n,i)=>({id:'a'+i,chains:[n],upload:1e9,download:1e9}))
 for(let i=0;i<2;i++)traffic.track(core,{connections:rows})
 assert.equal(core.traffic.proxy,4e9)
 assert.equal(core.traffic.direct,2e9)
 const save=vault.save
 vault.save=async()=>{throw Error('offline test')}
 await assert.rejects(act('switch',{id:a.profileId}))
 assert.equal((await app.state()).profileId,b.profileId)
 vault.save=save
 await act('switch',{id:a.profileId})
 await act('clear')
 b=await app.state()
 assert.equal(b.names.length,1)
 assert.equal(b.partner,'')
 assert.equal(b.selected,0)
 await act('clear')
 assert(!vault.exists())
 const series=[[50,55,50],[27,22,25],[80,81,80],[0,90,0],[40,42,41]]
 const results=[]
 for(const [i,eco,values] of [[-1,true,series],[-1,false,series],[-1,true,series.slice(1,3)],[-2,true,series.slice(3)],[-1,true,[[0],[0],[0],[0]]],[0,true,series]]){
  results.push(await app.simulate(i,eco,values))
 }
 assert.deepEqual(results.map(x=>x[0]),[1,1,0,1,-1,-1])
 assert.deepEqual(results[0][1],[3,3,1,1,3])
 assert.deepEqual(results[1][1],[3,3,3,3,3])
 assert.deepEqual(results[5][3][3],{ms:90,backup:true})
 const summary=require('crypto').createHash('sha256').update(JSON.stringify(results)).digest('hex').slice(0,12)
 console.log('PASS: source, markup, YAML/Base64, WG, DPAPI, merge, TUN config -t, no balance, rollback, 6 probe simulations. Result:',summary)
}
verify().catch(e=>{console.log(e.stack);process.exitCode=1}).finally(()=>{
 if(path.dirname(temp)===os.tmpdir()&&path.basename(temp).startsWith('XiaoFu-offline-'))fs.rmSync(temp,{recursive:true,force:true})
})
