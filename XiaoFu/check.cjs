'use strict'
// Installer preflight: do not start the VPN or access saved credentials.
const fs=require('node:fs'),path=require('node:path')
const read=f=>fs.readFileSync(path.join(__dirname,f),'utf8')
for(const file of fs.readdirSync(__dirname).filter(f=>f.endsWith('.cjs')))new Function(read(file))
new Function(read('index.html').split('<script>')[1].split('</script>')[0])
require('./updates.cjs').version(read('VERSION'))
require('./profiles.cjs')
require('./traffic.cjs')
for(const f of ['小付VPN.exe','Update.exe','TunBridge.exe','mihomo.exe','subscription.exe','CloseWindow.exe','geoip.dat','geosite.dat']){
 if(!fs.statSync(path.join(__dirname,f)).size)throw Error(f)
}
