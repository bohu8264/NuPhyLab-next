import assert from 'node:assert/strict'
import test from 'node:test'
import {createHash,createPublicKey,generateKeyPairSync,verify} from 'node:crypto'
import {execFileSync} from 'node:child_process'
import {mkdtemp,readFile,writeFile,rm,stat} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {sampler} from '../ui/phone/dictation.mjs'
import {prepareCertificate} from '../server/pad-certificate.mjs'

test('phone mono PCM sample counts, packet bounds, signed peaks and final partial block',()=>{
  for(const frequency of [16000,24000,44100,48000,96000]){
    const frames=[]
    const rate=sampler(frequency,frame=>frames.push(Buffer.from(frame)))
    const samples=Float32Array.from({length:frequency},(_,i)=>i<frequency/2?-1:1)
    for(let i=0;i<frequency;i+=997)rate.push(samples.slice(i,i+997))
    rate.flush()
    const data=Buffer.concat(frames.map(f=>f.subarray(1)))
    assert.equal(data.length,48000)
    assert.equal(data.readInt16LE(),-32767)
    assert.equal(data.readInt16LE(data.length-2),32767)
    assert.ok(frames.every(f=>f.length<=2049&&f[0]===1&&f.length%2===1))
  }
})

const host='fixture-workshop.lancert.dev',subdomain=host.split('.')[0]
const ip='192.168.7.1',agree='--agree-le-v1.8'
const ca='https://acme-v02.api.letsencrypt.org'
const termsOfService='https://letsencrypt.org/documents/LE-SA-v1.8-July-06-2026.pdf'
const json=(x,headers)=>Response.json(x,{headers})
const from64=data=>JSON.parse(Buffer.from(data,'base64url'))
const hash=data=>createHash('sha256').update(data).digest('base64url')
const temp=async t=>{
  const dir=await mkdtemp(join(tmpdir(),'pad-ca-test-'))
  t.after(()=>rm(dir,{recursive:true,force:true}))
  return dir
}

test('no registration on implicit consent, nonlocal IPs, agreement changes or rate limits',async t=>{
  const root=await temp(t)
  let calls=0
  const request=async url=>{
    assert.equal(url,ca+'/directory')
    calls++
    return json({meta:{termsOfService:'future'}})
  }
  await assert.rejects(prepareCertificate(ip,root,'',{request}),{result:2})
  for(const x of ['127.0.0.1','8.8.8.8','172.32.0.1','10.1.2.3/../'])await assert.rejects(prepareCertificate(x,root,agree,{request}),{result:1})
  assert.equal(calls,0)
  await assert.rejects(prepareCertificate(ip,root,agree,{request}),{result:2})
  assert.equal(calls,1)
  await assert.rejects(prepareCertificate(ip,root,agree,{request:async()=>new Response('',{status:429})}),{result:4})
})

test('isolated DNS and ACME fixture checks proof, account, CSR, key isolation and retry',{skip:process.platform!=='darwin'},async t=>{
  const root=await temp(t)
  const token='abcdefghijklmnopqrstuv'
  let publicKey,challenge,nonce=0,registrations=0,verified=false,certificate,updated=false
  const request=async(url,opts)=>{
    assert.equal(opts.redirect,'error')
    if(url===ca+'/directory')return json({meta:{termsOfService},newAccount:ca+'/account',newNonce:ca+'/nonce',newOrder:ca+'/order'})
    if(url==='https://lancert.dev/register/'+ip){
      registrations++
      return json({hostname:host,subdomain,username:'test-fixture',password:'fixture-secret'})
    }
    if(url==='https://lancert.dev/update'){
      assert.equal(opts.headers['X-Api-Key'],'fixture-secret')
      assert.deepEqual(JSON.parse(opts.body),{subdomain,txt:challenge})
      updated=true
      return json({txt:challenge})
    }
    const headers={'replay-nonce':'test-'+(++nonce)}
    if(url===ca+'/nonce')return new Response(null,{headers})
    const body=JSON.parse(opts.body),head=from64(body.protected),payload=body.payload&&from64(body.payload)
    assert.equal(head.url,url)
    assert.equal(head.nonce,'test-'+(nonce-1))
    assert.equal(head.alg,'ES256')
    if(head.jwk){
      publicKey=createPublicKey({key:head.jwk,format:'jwk'})
      challenge=hash(token+'.'+hash(JSON.stringify(head.jwk)))
    }else assert.equal(head.kid,ca+'/id')
    assert.ok(verify('sha256',Buffer.from(body.protected+'.'+body.payload),{key:publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(body.signature,'base64url')))
    switch(url){
      case ca+'/account':assert.equal(payload.termsOfServiceAgreed,true);return json({}, {...headers,location:ca+'/id'})
      case ca+'/order':
        assert.equal(payload.identifiers[0].value,host)
        return json({authorizations:[ca+'/auth'],finalize:ca+'/finalize'},{...headers,location:ca+'/order/1'})
      case ca+'/auth':return json({identifier:{type:'dns',value:host},status:verified?'valid':'pending',challenges:[{type:'dns-01',token,url:ca+'/challenge'}]},headers)
      case ca+'/challenge':assert.equal(updated,true);verified=true;return json({},headers)
      case ca+'/finalize':{
        assert.equal(verified,true)
        const csr=Buffer.from(payload.csr,'base64url')
        assert.ok(execFileSync('/usr/bin/openssl',['req','-inform','DER','-verify','-text','-noout'],{input:csr,stdio:['pipe','pipe','ignore']}).toString().includes('DNS:'+host))
        const signer=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey
        await writeFile(join(root,'sign.pem'),signer.export({type:'pkcs8',format:'pem'}),{mode:0o600})
        execFileSync('/usr/bin/openssl',['req','-new','-x509','-subj','/CN=fixture CA','-key',join(root,'sign.pem'),'-out',join(root,'ca.pem')])
        const request=execFileSync('/usr/bin/openssl',['req','-inform','DER'],{input:csr})
        certificate=execFileSync('/usr/bin/openssl',['x509','-req','-days','1','-CA',join(root,'ca.pem'),'-CAkey',join(root,'sign.pem'),'-set_serial','1'],{input:request,stdio:['pipe','pipe','pipe']})
        return json({},headers)
      }
      case ca+'/order/1':return json({status:'valid',certificate:ca+'/chain'},headers)
      case ca+'/chain':return new Response(certificate,{headers})
      default:throw Error('unexpected URL')
    }
  }
  const wait=async()=>{}
  await assert.rejects(prepareCertificate(ip,root,agree,{request,resolve:async()=>[],wait}),{result:3})
  const fake=async()=>[{address:'198.18.0.24'},{address:'198.19.11.52'}]
  let consulted=0
  const lan=async(name,expected)=>{
    assert.equal(name,host)
    assert.equal(expected,ip)
    consulted++
    return [{address:ip}]
  }
  for(const addresses of [['192.168.7.2'],['198.18.1.1',ip],['0.0.0.0'],['127.0.0.1']]){
    await assert.rejects(prepareCertificate(ip,root,agree,{request,resolve:async()=>addresses.map(address=>({address})),resolveLAN:lan,wait}),{result:3})
  }
  assert.equal(consulted,0)
  for(const resolveLAN of [async()=>[],async()=>[{address:ip},{address:'192.168.7.2'}],async()=>{throw Error()}]){
    await assert.rejects(prepareCertificate(ip,root,agree,{request,resolve:fake,resolveLAN,wait}),{result:3})
  }
  assert.equal(nonce,0)
  await prepareCertificate(ip,root,agree,{request,resolve:fake,resolveLAN:lan,wait})
  assert.equal(consulted,1)
  assert.equal(registrations,1)
  const file=join(root,ip,'endpoint.json')
  assert.equal((await stat(file)).mode&0o777,0o600)
  const result=JSON.parse(await readFile(file))
  assert.equal(result.host,host)
  assert.equal(Buffer.from(result.key,'base64').length,97)
  assert.equal(result.chain.length,1)
  await prepareCertificate(ip,root,agree,{request,resolve:async()=>[{address:ip}],resolveLAN:lan,wait})
  assert.equal(consulted,1)
  assert.equal(registrations,1)
})
