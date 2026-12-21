import test from 'node:test';
import assert from 'node:assert/strict';
import {DEFAULT_SIDEBAR_FEATURES,FEATURE_IDS,validateSidebarFeatures} from '../shared/sidebar-features.mjs';
import {appDraftFixture} from './helpers/app-draft-fixture.mjs';

test('Egg One can be added, opened and removed without altering the original sidebar order', async t=>{
  assert(!DEFAULT_SIDEBAR_FEATURES.includes('egg-one'));
  assert.deepEqual(validateSidebarFeatures(FEATURE_IDS),FEATURE_IDS);
  const old=['studio','key-buddy','control-deck','phone-trackpad','library'];
  const f=await appDraftFixture({state:{settings:{sidebarFeatures:[...old]}}});
  t.after(()=>f.unmount());
  await f.click('功能中心');
  f.child('FeatureCenter').props.onToggle('egg-one');
  await f.flush();
  assert.deepEqual(f.state.settings.sidebarFeatures,[...old,'egg-one']);
  await f.click('彩蛋');
  assert.ok(f.child('EggOne'));
  await f.click('功能中心');
  f.child('FeatureCenter').props.onToggle('egg-one');
  await f.flush();
  assert.deepEqual(f.state.settings.sidebarFeatures,old);
  assert(!f.button('彩蛋'));
});
