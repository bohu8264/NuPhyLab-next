import test from 'node:test';
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {mkdtemp, readFile, rm, writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {promisify} from 'node:util';
import {fileURLToPath} from 'node:url';

const run = promisify(execFile);
const root = fileURLToPath(new URL('../', import.meta.url));

test('Air75 recovery journals stay with their original keyboard across swaps and failed restores',
  {skip: process.platform !== 'darwin'}, async t => {
    const scratch = await mkdtemp(path.join(tmpdir(), 'nuphy-air75-recovery-'));
    t.after(() => rm(scratch, {recursive: true, force: true}));
    // Compile the real helper with only its CLI entry annotation removed. The test
    // entry point can instantiate a simulated transport, never the real CLI.
    const source = await readFile(path.join(root, 'native/HIDBridge.swift'), 'utf8');
    const entry = '@main\nenum HIDBridgeMain';
    assert.equal(source.split(entry).length, 2);
    const bridge = path.join(scratch, 'HIDBridge.swift');
    await writeFile(bridge, source.replace(entry, 'enum HIDBridgeMain'));
    const executable = path.join(scratch, 'recovery-checks');
    await run('swiftc', [bridge, 'native/LightingFunctionRow.swift', 'qa/Air75RecoveryIdentityChecks.swift',
      '-o', executable, '-framework', 'IOKit', '-framework', 'AppKit', '-framework', 'ApplicationServices'],
    {cwd: root, maxBuffer: 4 * 1024 * 1024});
    const {stdout} = await run(executable, [scratch], {maxBuffer: 1024 * 1024});
    const report = JSON.parse(stdout.trim().split('\n').at(-1));
    assert.ok(report.checks > 0);
    assert.equal(report.hardwareOpened, false);
    assert.equal(report.complete, true);
    t.diagnostic(JSON.stringify(report));
  });
