'use strict'
const http=require('node:http'),https=require('node:https'),tls=require('node:tls')
const net=require('node:net')
const host='127.0.0.1',downloadHost='speed.cloudflare.com'
const sampleBytes=64*1024

// Each test listener is bound to one proxy. Never mutate the shared Route selector.
async function isolate(cfg,download){
 const held=[]
 try{
  delete cfg['mixed-port']
  cfg.mode='rule'
  cfg.rules=['MATCH,REJECT']
  cfg['proxy-groups']=[]
  cfg.listeners=[]
  if(download){
   for(const p of cfg.proxies){
    const socket=net.createServer(c=>c.destroy())
    await new Promise((ok,no)=>socket.once('error',no).listen(0,host,ok))
    held.push(socket)
    cfg.listeners.push({name:'test-'+p.name,type:'http',listen:host,port:socket.address().port,proxy:p.name})
   }
  }
  return cfg.listeners.map(l=>l.port)
 }finally{for(const s of held)s.close()}
}

async function pool(indices,width,task){
 let cursor=0,failed
 const workers=Array.from({length:Math.min(indices.length,width)},async()=>{
  while(!failed&&cursor<indices.length){
   const i=indices[cursor++]
   try{await task(i)}catch(e){failed=e;return}
  }
 })
 await Promise.all(workers)
 if(failed)throw failed
}

// One process streams the samples. The CONNECT tunnel is pinned to a single local listener.
function download(port,signal,bytesLimit=sampleBytes){
 if(![65536,262144,2097152].includes(bytesLimit))throw Error('invalid sample size')
 return new Promise((resolve,reject)=>{
  const start=performance.now()
  let bytes=0,checked=false,finished=false,channel,req,secure,prefix=''
  const timer=setTimeout(()=>finish(checked&&bytes>0?'partial':'error'),12000)
  const cancel=()=>finish('error')
  function finish(status){
   if(finished)return
   finished=true;clearTimeout(timer);signal.removeEventListener('abort',cancel)
   req?.destroy();secure?.destroy();channel?.destroy();tunnel.destroy()
   if(status==='error'||/^\s*<(?:html|!doctype|head|body)/i.test(prefix))return reject(Error('sample failed'))
   const seconds=(performance.now()-start)/1000
   resolve({bytes,seconds,mbps:bytes*8/seconds/1e6,partial:status==='partial'})
  }
  const tunnel=http.request({hostname:host,port,method:'CONNECT',path:downloadHost+':443',headers:{Host:downloadHost+':443'},agent:false})
  tunnel.on('error',cancel)
  if(signal.aborted)return cancel()
  signal.addEventListener('abort',cancel,{once:true})
  tunnel.on('connect',(res,socket,head)=>{
   channel=socket
   if(finished)return socket.destroy()
   if(res.statusCode!==200||head.length)return cancel()
   const agent=new https.Agent({keepAlive:false})
   agent.createConnection=()=>secure=tls.connect({socket,servername:downloadHost,rejectUnauthorized:true})
   req=https.get({hostname:downloadHost,path:'/__down?bytes='+bytesLimit,agent,headers:{'Accept-Encoding':'identity','Cache-Control':'no-cache'}},response=>{
    if(response.statusCode!==200||/html/i.test(response.headers['content-type']||''))return cancel()
    checked=true
    response.on('data',chunk=>{
     if(prefix.length<128)prefix+=chunk.toString('latin1',0,128-prefix.length)
     bytes+=chunk.length
     if(bytes>bytesLimit)cancel()
    })
    response.on('error',cancel)
    response.on('end',()=>finish(bytes===bytesLimit?'ok':'error'))
   })
   req.on('error',cancel)
  })
  tunnel.end()
 })
}
module.exports={isolate,pool,download,sampleBytes}
