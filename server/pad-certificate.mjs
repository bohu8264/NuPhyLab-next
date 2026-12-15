// Invoked solely by the Mac's explicit certificate setup action. No web route,
// scheduled job, browser callback or Lab startup code invokes this helper.
import {createHash,createPrivateKey,createPublicKey,generateKeyPairSync,sign,X509Certificate} from 'node:crypto'
import {execFileSync} from 'node:child_process'
import {isIPv4} from 'node:net'
import {lookup,Resolver} from 'node:dns/promises'
import {networkInterfaces} from 'node:os'
import {mkdir,lstat,readFile,rename,writeFile,unlink} from 'node:fs/promises'
import {join,isAbsolute} from 'node:path'
import {setTimeout as sleep} from 'node:timers/promises'
import {pathToFileURL} from 'node:url'

const ca='https://acme-v02.api.letsencrypt.org'
const registration='https://lancert.dev'
const terms='https://letsencrypt.org/documents/LE-SA-v1.8-July-06-2026.pdf'
const digest=value=>createHash('sha256').update(value).digest('base64url')
const encode=value=>Buffer.from(JSON.stringify(value)).toString('base64url')
const keyPair=()=>generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey
const pem=key=>key.export({type:'pkcs8',format:'pem'})
const fail=code=>{throw Object.assign(new Error('Certificate setup failed'),{result:code})}

async function makeCSR(host,key,dir){
  // Only the public DNS name goes into the OpenSSL configuration. The
  // signing key never appears in the command line or in a temporary file.
  const config=join(dir,'request-'+process.pid+'.cnf')
  await writeFile(config,'[req]\ndistinguished_name=dn\nreq_extensions=extensions\n[dn]\n[extensions]\nsubjectAltName=DNS:'+host+'\n',{mode:0o600,flag:'wx'})
  try{
    return execFileSync('/usr/bin/openssl',['req','-new','-config',config,'-sha256','-key','/dev/stdin','-subj','/CN='+host,'-outform','DER'],
      {input:pem(key),timeout:5000,stdio:['pipe','pipe','ignore']}).toString('base64url')
  }finally{await unlink(config)}
}

// Some Mac VPNs substitute a synthetic 198.18.0.0/15 address. Check just
// this name against DHCP DNS on the selected LAN, as a phone on that Wi-Fi
// would. Never change the system resolver or fall back to a public resolver.
async function lanLookup(host,ip){
  const iface=Object.entries(networkInterfaces()).find(([,list])=>list.some(n=>n.address===ip))?.[0]
  if(!iface||!/^en\d+$/.test(iface))return []
  const servers=execFileSync('/usr/sbin/ipconfig',['getoption',iface,'domain_name_server'],
    {encoding:'utf8',timeout:1500,stdio:['ignore','pipe','ignore']}).trim().split(/\s+/).filter(isIPv4)
  if(!servers.length)return []
  const resolver=new Resolver({timeout:1800,tries:1})
  resolver.setServers(servers.slice(0,2))
  return (await resolver.resolve4(host)).map(address=>({address}))
}

export async function prepareCertificate(ip,root,agreement,{request=fetch,resolve=lookup,resolveLAN=lanLookup,wait=sleep}={}){
  if(agreement!=='--agree-le-v1.8')fail(2)
  if(!isAbsolute(root)||!isIPv4(ip)||!/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip))fail(1)
  const dir=join(root,ip)
  for(const path of [root,dir]){
    await mkdir(path,{mode:0o700,recursive:true})
    const info=await lstat(path)
    if(!info.isDirectory()||info.uid!==process.getuid()||(info.mode&0o077)!==0)fail(1)
  }
  async function load(file){
    const name=join(dir,file)
    try{
      const info=await lstat(name)
      if(!info.isFile()||info.uid!==process.getuid()||(info.mode&0o077)!==0||info.size>65536)fail(1)
      return JSON.parse(await readFile(name,'utf8'))
    }catch(e){if(e.code==='ENOENT')return null;throw e}
  }
  async function save(file,data){
    const dest=join(dir,file),tmp=dest+'.'+process.pid
    await writeFile(tmp,JSON.stringify(data),{mode:0o600,flag:'wx'})
    await rename(tmp,dest)
  }
  async function send(url,options={}){
    let r
    try{r=await request(url,{...options,redirect:'error',signal:AbortSignal.timeout(12000)})}
    catch(e){if(e.name==='TimeoutError'||e.cause?.code)fail(5);throw e}
    if(r.status===429)fail(4)
    return r
  }
  async function json(url,options){
    const r=await send(url,options)
    if(!r.ok)fail(1)
    return r.json()
  }
  const directory=await json(ca+'/directory')
  if(directory.meta?.termsOfService!==terms)fail(2)
  let config=await load('registration.json')
  if(!config){
    const record=await json(registration+'/register/'+ip,{method:'POST'})
    config={record,account:pem(keyPair())}
    await save('registration.json',config)
  }
  const {hostname:host,subdomain,username,password}=config.record
  if(!/^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$/.test(subdomain)||host!==subdomain+'.lancert.dev'||!username||!password)fail(1)
  const account=createPrivateKey(config.account)
  const {crv,kty,x,y}=createPublicKey(account).export({format:'jwk'})
  const jwk={crv,kty,x,y}
  let nonce,kid
  function caURL(url){
    if(typeof url!=='string'||new URL(url).origin!==ca)fail(1)
    return url
  }
  async function post(url,content){
    for(let i=0;i<2;i++){
      if(!nonce)nonce=(await send(caURL(directory.newNonce),{method:'HEAD'})).headers.get('replay-nonce')
      if(!nonce)fail(1)
      const header=encode({alg:'ES256',nonce,url:caURL(url),...(kid?{kid}:{jwk})})
      const payload=content===undefined?'':encode(content)
      const signature=sign('sha256',Buffer.from(header+'.'+payload),{key:account,dsaEncoding:'ieee-p1363'}).toString('base64url')
      const r=await send(url,{method:'POST',headers:{'content-type':'application/jose+json'},body:JSON.stringify({protected:header,payload,signature})})
      nonce=r.headers.get('replay-nonce')
      if(r.ok)return r
      const problem=await r.json()
      if(problem.type?.endsWith(':rateLimited'))fail(4)
      if(!problem.type?.endsWith(':badNonce'))fail(1)
    }
    fail(1)
  }
  async function poll(url){
    for(let i=0;i<22;i++){
      const r=await post(url)
      const state=await r.json()
      if(state.status==='valid')return state
      if(!['pending','processing','ready'].includes(state.status))fail(1)
      await wait(Math.min(10,Math.max(2,Number(r.headers.get('retry-after'))||2))*1000)
    }
    fail(1)
  }
  // A real address mismatch (including mixed results) is never overridden.
  for(let i=0;i<3;i++){
    let answers=await resolve(host,{family:4,all:true}).catch(()=>[])
    if(answers.length&&answers.every(r=>/^198\.1[89]\./.test(r.address))){
      answers=await resolveLAN(host,ip).catch(()=>[])
    }
    if(answers.length&&answers.every(r=>r.address===ip))break
    if(i===2)fail(3)
    await wait(1000)
  }
  const created=await post(directory.newAccount,{termsOfServiceAgreed:true})
  kid=caURL(created.headers.get('location'))
  const order=await post(directory.newOrder,{identifiers:[{type:'dns',value:host}]})
  const orderURL=caURL(order.headers.get('location'))
  const pending=await order.json()
  if(pending.authorizations.length!==1)fail(1)
  const authorization=caURL(pending.authorizations[0])
  const auth=await (await post(authorization)).json()
  if(auth.identifier?.type!=='dns'||auth.identifier.value!==host)fail(1)
  if(auth.status!=='valid'){
    const challenge=auth.challenges.find(c=>c.type==='dns-01')
    if(!challenge||!/^[-_A-Za-z0-9]{16,}$/.test(challenge.token))fail(1)
    const txt=digest(challenge.token+'.'+digest(JSON.stringify(jwk)))
    const published=await json(registration+'/update',{method:'POST',headers:{'content-type':'application/json','X-Api-User':username,'X-Api-Key':password},body:JSON.stringify({subdomain,txt})})
    if(published.txt!==txt)fail(1)
    await wait(5000)
    await post(challenge.url,{})
    await poll(authorization)
  }
  const serverKey=keyPair()
  await post(pending.finalize,{csr:await makeCSR(host,serverKey,dir)})
  const ready=await poll(orderURL)
  const chainPEM=await (await post(ready.certificate)).text()
  const chain=chainPEM.match(/-----BEGIN CERTIFICATE-----[^-]+-----END CERTIFICATE-----/g)?.map(part=>new X509Certificate(part))
  if(!chain?.length||chain[0].checkHost(host)!==host||!chain[0].checkPrivateKey(serverKey))fail(1)
  const key=serverKey.export({format:'jwk'})
  const raw=Buffer.concat([Buffer.from([4]),...[key.x,key.y,key.d].map(s=>Buffer.from(s,'base64url'))])
  await save('endpoint.json',{address:ip,host,key:raw.toString('base64'),chain:chain.map(c=>c.raw.toString('base64'))})
}

if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  const limit=setTimeout(()=>process.exit(5),65000)
  try{await prepareCertificate(process.argv[2],process.argv[3],process.argv[4])}
  catch(error){process.exitCode=error.result||1}
  finally{clearTimeout(limit)}
}
