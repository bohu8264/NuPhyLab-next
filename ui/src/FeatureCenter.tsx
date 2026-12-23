import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {useState} from 'react';
import {Plus,Minus,ArrowUpRight,Search} from 'lucide-react';
import {LabSymbol} from './LabSymbol';
export {LabSymbol};
import {useLanguage} from './i18n';
import type {FeatureId} from '../../shared/sidebar-features.mjs';
import './feature-center.css';

export const features = [
  {id:'studio',zh:'灯光创作',en:'Lighting Studio',description:['给按键上色，制作动画和互动灯效。','Paint keys and create animations or interactive effects.']},
  {id:'library',zh:'作品库',en:'Library',description:['预览、播放和编辑灯效与演奏。','Keep, preview and edit your lighting and music in one place.']},
  {id:'codex',zh:'AI 助手',en:'AI Assistant',description:['用键盘查看和切换 Codex 或 Claude Code 任务。','Check and switch Codex or Claude Code tasks from the keyboard.']},
  {id:'game',zh:'灯光游戏',en:'Lighting Games',description:['在键盘上玩反应、记忆和街机小游戏。','Play reaction, memory and arcade games on your keyboard.']},
  {id:'typing-sounds',zh:'模拟声浪',en:'Typing Sounds',description:['为打字搭配喜欢的声音，单独调节大键音量。','Give your typing a new sound, with separate levels for larger keys.']},
  {id:'music',zh:'演奏模式',en:'Music Mode',description:['把键盘变成乐器，录制旋律、鼓点与声音片段。','Turn your keyboard into an instrument. Record melodies, drums and clips.']},
  {id:'selection-question',zh:'智能框选',en:'Smart Selection',description:['框选内容，快速翻译、总结、解释或起草回复。','Select anything to translate, summarize, explain or draft a reply.']},
  {id:'drag-convert',zh:'拖拽转换',en:'Drag Convert',description:['拖动文件，完成格式转换、压缩与解压。','Convert, compress and extract files with a drag.']},
  {id:'voice-input',zh:'语音输入',en:'Voice Input',description:['说话后自动整理语句，填入当前输入框。','Speak, refine your wording and insert it into the current text field.']},
  {id:'dock-scenes',zh:'Dock 场景',en:'Dock Scenes',description:['按场景整理 Mac 的 Dock，用快捷键切换固定应用。','Organize pinned Mac apps into scenes and switch your Dock with a shortcut.']},
  {id:'screen-awareness',zh:'AI 屏幕感知',en:'Screen Awareness',description:['用文字或语音询问屏幕上的内容。','Ask about the full display or a selected area by text or voice, then follow up.']},
  {id:'phone-trackpad',zh:'手机触控板',en:'Phone Trackpad',description:['手机扫码，在同一局域网内控制 Mac 指针。','Scan to move, click and scroll on your Mac over the local network.']},
  {id:'control-deck',zh:'控制台',en:'Control Deck',description:['用按键或浮窗执行常用操作。','Run frequent actions from a shortcut or a floating panel.']},
  {id:'desktop-shelf',zh:'桌面临时暂存台',en:'Desktop Shelf',description:['收集文件、图片、链接与文字，再一起拖出或处理。','Collect files, images, links and text, then drag or process them together.']},
  {id:'smart-clipboard',zh:'智能剪贴板',en:'Smart Clipboard',description:['搜索本机剪贴板历史，点选复制，或交给 AI 处理。','Search your local clipboard history, click an entry to copy it or use AI to edit it.']},
  {id:'screen-replay',zh:'刚刚怎么了',en:'Instant Replay',description:['保存并回看最近 15 秒的屏幕画面。','Save the last 15 seconds of your screen to see what just happened.']},
  {id:'color-picker',zh:'取色器',en:'Color Picker',description:['从屏幕取色，将 HEX 色号复制到剪贴板。','Pick a color anywhere on screen and copy its hex code.']},
  {id:'keyboard-pocket',zh:'键盘口袋',en:'Keyboard Pocket',description:['随手收纳文字、图片与文件，用快捷键取用。','Keep text, images and files ready to use with a shortcut.']},
  {id:'key-buddy',zh:'键盘搭子',en:'Key Buddy',description:['让猫咪陪你打字，或给阿尼亚喂颗花生。','Type along with a cat or share a peanut with Anya.']},
  {id:'egg-one',zh:'彩蛋',en:'Easter Eggs',description:['藏在日常使用里的小惊喜。','A little surprise to discover.']},
] satisfies {id:FeatureId;zh:string;en:string;description:string[]}[];

const groups = {
  creative: ['创作与娱乐', 'Create & play'],
  input: ['AI 与输入', 'AI & input'],
  desktop: ['桌面工具', 'Desktop tools'],
  files: ['文件与剪贴板', 'Files & clipboard'],
  fun: ['趣味互动', 'Just for fun'],
} as const;
const groupById:Record<FeatureId, keyof typeof groups> = {
  studio:'creative', library:'creative', game:'creative', music:'creative',
  'typing-sounds':'creative', codex:'input', 'selection-question':'input', 'screen-awareness':'input',
  'voice-input':'input', 'phone-trackpad':'desktop', 'control-deck':'desktop', 'dock-scenes':'desktop', 'screen-replay':'desktop',
  'color-picker':'desktop', 'smart-clipboard':'files', 'drag-convert':'files', 'desktop-shelf':'files',
  'keyboard-pocket':'files',
  'key-buddy':'fun', 'egg-one':'fun',
};

export function FeatureCenter({added,busy,onToggle,onOpen}:{added:FeatureId[];busy:boolean;onToggle:(id:FeatureId)=>void;onOpen:(id:FeatureId)=>void}) {
  const en=useLanguage()==='en', [search,setSearch]=useState(''), [addedOnly,setAddedOnly]=useState(false);
  const query=search.trim().toLowerCase();
  const visible=features.filter(feature=>(!addedOnly||added.includes(feature.id)) &&
    [feature.zh,feature.en,...groups[groupById[feature.id]],...feature.description].join(' ').toLowerCase().includes(query));
  return <section className="feature-center">
    <div className="feature-center-intro">
      <div className="feature-scopes lab-segments" role="group" aria-label={en?'Show features':'显示功能'}><GlassLens value={Number(addedOnly)}/>
        <button aria-pressed={!addedOnly} onClick={()=>setAddedOnly(false)}>{en?'All features':'全部功能'}</button>
        <button aria-pressed={addedOnly} onClick={()=>setAddedOnly(true)}>{en?'Added':'已添加'} · {added.length}</button>
      </div>
      <label className="feature-search"><Search size={16}/><input type="search" value={search}
        onChange={event=>setSearch(event.target.value)} onKeyDown={event=>{if(event.key==='Escape'&&!event.nativeEvent.isComposing)setSearch('');}}
        aria-label={en?'Search features':'搜索功能'} placeholder={en?'Search features':'搜索功能'}/></label>
    </div>
    <p className="feature-usage" id="feature-usage">{en
      ?'Add tools to the sidebar. Removing one turns off its shortcuts and features, keeping your content and settings.'
      :'添加后会出现在侧边栏。移除会停用功能和快捷键，保留内容与设置。'}</p>
    {Object.entries(groups).map(([id,labels])=>{
      const items=visible.filter(feature=>groupById[feature.id]===id);
      if (!items.length) return null;
      return <section key={id} className="feature-section" data-section={id} aria-labelledby={'tools-'+id}>
        <h2 id={'tools-'+id}>{labels[en?1:0]}</h2>
        <div className="feature-grid">{items.map(feature=>{
          const on=added.includes(feature.id),name=en?feature.en:feature.zh;
          const action=(on?(en?'Remove ':'移除'):(en?'Add ':'添加'))+name;
          return <article key={feature.id} className="feature-card" data-feature={feature.id}>
            <span className="feature-icon"><LabSymbol name={feature.id} size={22}/></span>
            <div className="feature-card-heading"><h3>{name}</h3><p>{feature.description[en?1:0]}</p></div>
            <div className="feature-card-actions">
              {on&&<button disabled={busy} onClick={()=>onOpen(feature.id)} aria-label={(en?'Open ':'打开')+name}>{en?'Open':'打开'}<ArrowUpRight size={13}/></button>}
              <button className={on?'feature-remove':'feature-add'} disabled={busy} aria-label={action} title={action}
                aria-describedby={on?'feature-usage':undefined} onClick={()=>onToggle(feature.id)}>
                {on?<Minus size={16}/>:<><Plus size={14}/>{en?'Add':'添加'}</>}
              </button>
            </div>
          </article>;
        })}</div>
      </section>;
    })}
    {!visible.length&&<div className="feature-empty">
      <p role="status">{query?(en?'No matching features':'没有找到匹配的功能'):(en?'No tools in your sidebar yet':'侧边栏还没有添加功能')}</p>
      <button className="text-button" onClick={()=>{setSearch('');setAddedOnly(false);}}>{en?'Show all features':'查看全部功能'}</button>
    </div>}
  </section>;
}
