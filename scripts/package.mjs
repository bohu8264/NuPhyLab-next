import { cp, mkdir, writeFile, readFile, chmod, rm } from "node:fs/promises";
import { execFileSync } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {signingIdentity,signApp,BUNDLE_ID,requireDistributionIdentity} from './signing.mjs';
import {runtimePath,verifyRuntime} from './fetch-node.mjs';
import {access} from 'node:fs/promises';
import {constants} from 'node:fs';
import {releaseNotes} from './release-notes.mjs';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const app = path.resolve(
    process.argv[2] ?? path.join(root, "release/NuPhy Lab.app"),
  ),
  contents = path.join(app, "Contents"),
  resources = path.join(contents, "Resources");
// Resolve signing before touching a previous package. Never modify an app whose
// processes are running: macOS may retain the old executable signature in memory.
const identity = signingIdentity();
if (process.env.AIR_STUDIO_DISTRIBUTION === '1' || identity.name.startsWith('Developer ID Application: '))
  requireDistributionIdentity(identity, execFileSync('/usr/bin/security',['find-identity','-v','-p','codesigning'],{encoding:'utf8'}));
const {version} = JSON.parse(await readFile(path.join(root,'package.json'),'utf8'));
const updates = JSON.parse(await readFile(path.join(root,'config/updates.json'),'utf8'));
if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error('Invalid app version.');
const updateNotes=releaseNotes(JSON.parse(await readFile(path.join(root,`updates/release-notes/${version}.json`),'utf8')),version);
// The bundled runtime must not depend on anything outside the .app. A package
// manager's node links against its own libraries and would fail on another Mac.
const runtime = await (async () => {
  for (const candidate of [process.env.AIR_STUDIO_NODE, runtimePath(), process.execPath]) {
    if (!candidate) continue;
    try { await access(candidate, constants.X_OK); } catch { continue; }
    await verifyRuntime(candidate);
    return candidate;
  }
  throw new Error('找不到可用的 Node 运行时。请运行 npm run fetch-node。');
})();
const running = execFileSync('/bin/ps',['-axo','comm='],{encoding:'utf8'}).split('\n');
if(running.some(command=>command.trim().startsWith(app+'/Contents/')))
  throw new Error('此应用仍在运行。请先退出，或打包到另一个临时目录后整体替换。');
await rm(app, { recursive: true, force: true });
await mkdir(path.join(contents, "MacOS"), { recursive: true });
await mkdir(path.join(resources, "runtime"), { recursive: true });
await mkdir(path.join(contents,'Frameworks'),{recursive:true});
await writeFile(path.join(resources,'update-metadata.json'),JSON.stringify({version,releaseNotesVersion:updateNotes.version,releaseNotesSHA256:updateNotes.sha256},null,2)+'\n');
// ditto preserves Sparkle's versioned symlinks and executable permissions.
execFileSync('/usr/bin/ditto',[path.join(root,'vendor/sparkle/Sparkle.framework'),path.join(contents,'Frameworks/Sparkle.framework')]);
await cp(path.join(root,"assets/voice-input"),path.join(resources,"voice-input"),{recursive:true});
await cp(path.join(root,"assets/typing-sounds"),path.join(resources,"typing-sounds"),{recursive:true});
await cp(path.join(root,"assets/drag-convert-licenses"),path.join(resources,"drag-convert-licenses"),{recursive:true});
// "hooks" carries the Claude Code hook scripts the app installs on request.
// Design references and QA screenshots stay in the source checkout; the app
// does not load docs at runtime.
for (const name of ["server", "shared", "hooks"])
  await cp(path.join(root, name), path.join(resources, name), {
    recursive: true,
  });
await cp(path.join(root, "ui/dist"), path.join(resources, "ui/dist"), {
  recursive: true,
});
await cp(
  path.join(root, "bin/HIDBridge"),
  path.join(resources, "bin/HIDBridge"),
  { recursive: true },
);
await cp(
  path.join(root, "bin/AirStudio"),
  path.join(contents, "MacOS/AirStudio"),
);
await cp(runtime, path.join(resources, "runtime/node"));
// Keep the runtime and all its exported symbols. Only local/debug symbols are
// removed before signing; executable sections and bundled features are intact.
execFileSync('/usr/bin/strip', ['-x', '-S', path.join(resources, 'runtime/node')]);
await cp(
  path.join(root, "assets/LICENSE.node"),
  path.join(resources, "runtime/LICENSE.node"),
);
await cp(
  path.join(root, "assets/LICENSE.nuphy-leds"),
  path.join(resources, "LICENSE.nuphy-leds"),
);
for (const file of ["README.md", "README.zh-CN.md", "LICENSE", "THIRD_PARTY_NOTICES.md"]) {
  try {
    await cp(path.join(root, file), path.join(resources, file));
  } catch {}
}
try {
  await cp(
    path.join(root, "assets/AppIcon.icns"),
    path.join(resources, "AppIcon.icns"),
  );
} catch {}
await writeFile(
  path.join(contents, "Info.plist"),
  `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AirStudio</string><key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
<key>CFBundleName</key><string>NuPhy Lab</string><key>CFBundleDisplayName</key><string>NuPhy Lab</string>
<key>CFBundleVersion</key><string>${version}</string><key>CFBundleShortVersionString</key><string>${version}</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>CFBundleAllowMixedLocalizations</key><true/>
<key>SUFeedURL</key><string>${updates.feedURL}</string>
<key>SUPublicEDKey</key><string>${updates.publicKey}</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUAutomaticallyUpdate</key><false/>
<key>SUScheduledCheckInterval</key><integer>3600</integer>
<key>SUEnableSystemProfiling</key><false/>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireSignedFeed</key><true/>
<key>LSMinimumSystemVersion</key><string>13.5</string><key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>允许配对的手机控制 Mac 指针，并在按住说话时传送语音。</string>
<key>NSCameraUsageDescription</key><string>NuPhy Lab 在本机追踪你的指尖，用于绘制键盘灯光。摄像头画面仅在内存中处理。</string>
<key>NSMicrophoneUsageDescription</key><string>用于你主动开始的语音控制、语音输入、智能框选语音及麦克风律动。语音输入录音发送至你配置的识别服务，临时录音处理后删除；其他声音在本机处理。</string>
<key>NSAudioCaptureUsageDescription</key><string>将电脑播放的声音转换为键盘律动灯效。声音仅在本机分析，不保存或上传。</string>
<key>NSSpeechRecognitionUsageDescription</key><string>未配置完整语音服务时，手机听写由 Mac 本机识别。语音指令和框选问题的文字会发送给你配置的模型服务。</string>
<key>NSScreenCaptureUsageDescription</key><string>智能框选截取选区供识别。开启全屏回放后，在本机内存中缓存最近 15 秒的无声画面，按保存时写入影片文件夹。</string>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>Run My Commands in NuPhy Lab</string></dict>
<key>NSMessage</key><string>nuPhySelectedText</string><key>NSPortName</key><string>NuPhy Lab</string>
<key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
<key>NSRequiredContext</key><dict/>
</dict></array>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSInputMonitoringUsageDescription</key><string>仅在启用按键触发、全局快捷键或模拟声浪后监听按键，保留正常输入，不记录输入内容。</string>
</dict></plist>`,
);
// Permission prompts follow the system language, independently of the page language.
for (const [locale,microphone] of Object.entries({
  en:'Records only when you start Voice Control, Voice Input, Smart Selection speech or microphone lighting. Voice Input sends audio to your configured speech service and deletes temporary recordings after processing. Other audio is processed locally.',
  'zh-Hans':'用于你主动开始的语音控制、语音输入、智能框选语音及麦克风律动。语音输入录音发送至你配置的识别服务，临时录音处理后删除；其他声音在本机处理。'
})) {
  const folder=path.join(resources,locale+'.lproj');await mkdir(folder,{recursive:true});
  await writeFile(path.join(folder,'ServicesMenu.strings'), '"Run My Commands in NuPhy Lab" = '+JSON.stringify(locale==='en'?'Run My Commands in NuPhy Lab':'使用 NuPhy Lab 处理选中文字')+';\n');
  await writeFile(path.join(folder,'InfoPlist.strings'),'"NSMicrophoneUsageDescription" = '+JSON.stringify(microphone)+';\n' +
    '"NSLocalNetworkUsageDescription" = '+JSON.stringify(locale==='en'?'Connect a phone you approve for pointer control and hold-to-talk dictation on your local network.':'允许配对的手机控制 Mac 指针，并在按住说话时传送语音。')+';\n' +
    '"NSCameraUsageDescription" = '+JSON.stringify(locale==='en'?'NuPhy Lab tracks your fingertip on this Mac to paint keyboard lights. Camera images stay in memory.':'NuPhy Lab 在本机追踪你的指尖，用于绘制键盘灯光。摄像头画面仅在内存中处理。')+';\n' +
    '"NSAudioCaptureUsageDescription" = '+JSON.stringify(locale==='en'?'Analyzes audio playing on this Mac to animate keyboard lighting. Audio is processed locally and is never saved or uploaded.':'将电脑播放的声音转换为键盘律动灯效。声音仅在本机分析，不保存或上传。')+';\n' +
    '"NSInputMonitoringUsageDescription" = '+JSON.stringify(locale==='en'?'Monitors key presses for key-triggered lighting, global shortcuts or typing sounds when enabled. Typed content is never recorded.':'仅在启用按键触发、全局快捷键或模拟声浪后监听按键，保留正常输入，不记录输入内容。')+';\n' +
    '"NSScreenCaptureUsageDescription" = '+JSON.stringify(locale==='en'?'Smart Selection captures the selected region. When Instant Replay is on, the last 15 seconds of the display are buffered locally without audio. Saving writes a clip to Movies.':'智能框选截取选区供识别。开启全屏回放后，在本机内存中缓存最近 15 秒的无声画面，按保存时写入影片文件夹。')+';\n' +
    '"NSSpeechRecognitionUsageDescription" = '+JSON.stringify(locale==='en'?'This Mac transcribes phone dictation when Voice Input services are not configured. Voice commands and Smart Selection questions go to your configured model service as text.':'未配置完整语音服务时，手机听写由 Mac 本机识别。语音指令和框选问题的文字会发送给你配置的模型服务。')+';\n');
}
// Record how this bundle was signed. An ad-hoc signature has no stable code
// identity, so macOS silently stops honouring an existing permission grant
// after a rebuild; the app has to be able to say that out loud.
await writeFile(
  path.join(resources, "signing.json"),
  JSON.stringify({ version, platform: process.platform, arch: process.arch, adhoc: identity.adhoc === true, apple: identity.apple === true, identity: identity.name, packagedAt: new Date().toISOString() }, null, 2),
);
signApp(app,identity);
console.log("Packaged: " + app);
console.log("Runtime: " + runtime);
console.log("Signing: " + identity.name);
console.log("Bundle id: " + BUNDLE_ID);
if (!identity.adhoc && !identity.apple)
  console.log(
    "提醒：使用自签名证书。代码标识在重新打包后保持不变，已授予的输入监控／辅助功能权限继续有效；" +
      "但该证书不是 Apple 签发，未经公证，其他 Mac 打开时仍会出现 Gatekeeper 提示。",
  );
if (identity.adhoc)
  console.log(
    "提醒：本机没有 Apple 代码签名证书，本次使用 ad-hoc 临时签名。" +
      "每次重新打包都会改变代码标识，需要重新授予输入监控与辅助功能权限；" +
      "该包未经 Developer ID 签名或 Apple 公证，其他 Mac 打开时会出现 Gatekeeper 提示。",
  );
