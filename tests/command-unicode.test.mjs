import assert from 'node:assert/strict';
import {request} from 'node:http';
import {setTimeout as delay} from 'node:timers/promises';
import test from 'node:test';
import {fakeService} from './helpers/fake-service.mjs';

// Split a real HTTP upload inside a character, as can happen with large animations.
function upload(service, body, cuts) {
  return new Promise((resolve, reject) => {
    const req = request(new URL('/api/command', service.url), {
      method:'POST', signal:AbortSignal.timeout(8000),
      headers:{'X-Air-Token':service.token,'Content-Type':'application/json'}
    }, async res => {
      try {
        res.setEncoding('utf8');
        let text = '';
        for await (const chunk of res) text += chunk;
        resolve({status:res.statusCode, ...JSON.parse(text)});
      } catch (error) { reject(error); }
    });
    req.on('error', reject);
    (async () => {
      let offset = 0;
      for (const cut of cuts) {
        req.write(body.subarray(offset, cut));
        offset = cut;
        await delay(65);
      }
      req.end(body.subarray(offset));
    })().catch(reject);
  });
}

test('lighting import preserves names split inside Chinese and emoji across HTTP chunks', async t => {
  const service = await fakeService(t, {firmwareOffline:true});
  const name = '折光 🌈 Über';
  const body = Buffer.from(JSON.stringify({op:'importScenes', scenes:[{name,colors:Array(84).fill('#123456')}]}));
  const reply = await upload(service, body, [body.indexOf('折')+1, body.indexOf('🌈')+2, body.indexOf('Ü')+1]);
  assert.equal(reply.status, 200);
  assert.equal((await service.state()).scenes[0].name, name);
});

test('lighting upload rejects invalid UTF-8 and counts the 8 MiB limit in bytes before saving', async t => {
  const service = await fakeService(t, {firmwareOffline:true});
  const scene = {name:'invalid', colors:Array(84).fill('#123456')};
  const invalid = Buffer.from(JSON.stringify({op:'saveScene',scene}));
  invalid[invalid.indexOf('invalid')] = 0xff;
  const damaged = await upload(service, invalid, []);
  assert.equal(damaged.status, 400);
  const over = Buffer.from(JSON.stringify({op:'saveScene',scene,extra:'灯'.repeat(2800000)}));
  assert.equal((await upload(service, over, [])).status, 413);
  assert.deepEqual((await service.state()).scenes, []);
  assert.equal((await service.command({op:'saveScene',scene})).status, 200);
});
