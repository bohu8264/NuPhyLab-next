import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {useMemo,useState,type ReactNode} from 'react';
import {createPortal} from 'react-dom';
import {FolderOpen,Search,Plus,Lightbulb,Music2} from 'lucide-react';
import {Library, LightingFilters, lightingKindLabel, matchesLightingWork, PresetKeyboard, type LightingFilter, type PresetStyle} from './Library';
import {MusicWorks,type WorkSource} from './music/MusicWorks';
import {initialSession} from './music/model';
import {withNewId} from './music/client';
import type {MusicEntry} from './music/MusicLab';
import {useLanguage,t as tr} from './i18n';
import {displayPresetName} from '../../shared/preset-names.mjs';
import {presetCatalog} from './presets';
import {lightingPresetKind} from '../../shared/presets.mjs';
import {Button,Modal} from './primitives';
import type {Scene} from './types';
import type {ComponentProps} from 'react';
import './unified-library.css';

export type LibraryFilter='all'|'lighting'|'music';
export function UnifiedLibrary({filter,onFilter,source,onSource:setSource,lightingAdded,musicAdded,onMusicEdit,onBrowse=()=>{},...lighting}:ComponentProps<typeof Library>&{source:WorkSource;onSource:(value:WorkSource)=>void;filter:LibraryFilter;onFilter:(value:LibraryFilter)=>void;lightingAdded:boolean;musicAdded:boolean;onMusicEdit:(entry:MusicEntry)=>void|Promise<void>;onBrowse?:()=>void}) {
  const en=useLanguage()==='en';
  const [search,setSearch]=useState(''),[musicCount,setMusicCount]=useState(0),[newOpen,setNewOpen]=useState(false),[inspect,setInspect]=useState<Scene|null>(null);
  const [kind,setKind]=useState<LightingFilter>('all'),[style,setStyle]=useState<PresetStyle>('all');
  // The editors own import, save barriers and busy state. Only their buttons move.
  const [actionsHost,setActionsHost]=useState<HTMLDivElement|null>(null);
  const renderActions=(actions:ReactNode)=>actionsHost ? createPortal(actions,actionsHost) : null;
  const query=search.trim().toLowerCase();
  const catalog=useMemo(()=>lighting.layout.length?presetCatalog(lighting.layout):[],[lighting.layout]);
  const lightingWorks=source==='presets'?catalog:(lighting.state?.scenes??[]);
  const lightingCount=lightingWorks.filter(work=>matchesLightingWork(work,query,kind,style)).length;
  const count=(filter==='music'||source==='deleted'?0:lightingCount)+(filter==='lighting'?0:musicCount);
  const filtered=query!=='' || (filter!=='music' && (kind!=='all' || (source==='presets' && style!=='all')));
  function resetLightingFilters(){setKind('all');setStyle('all');}
  function chooseLighting(kind:LightingFilter){
    onBrowse();setInspect(null);setKind(kind);setStyle('all');
    if(filter==='all')onFilter('lighting');
  }
  const editLabel=lightingAdded?(en?'Continue editing':'继续编辑'):(en?'Add Lighting Studio & edit':'添加灯光创作并编辑');
  function changeFilter(value:LibraryFilter){onBrowse();onFilter(value);setInspect(null);setSource('presets');resetLightingFilters();}
  function newMusic(){setNewOpen(false);void onMusicEdit({requestId:crypto.randomUUID(),session:withNewId({...initialSession(),name:en?'My performance':'我的演奏'})});}
  return <section className="unified-library">
    <div className="unified-library-toolbar">
      <div className="unified-filter lab-segments" role="group" aria-label={en?'Work type':'作品类型'}><GlassLens value={filter}/>{(['all','lighting','music'] as const).map((value,i)=><button key={value} aria-pressed={filter===value} onClick={()=>changeFilter(value)}>{(en?['All','Lighting','Music']:['全部','灯光','演奏'])[i]}</button>)}</div>
      <label className="unified-search"><Search size={15}/><input type="search" value={search} onChange={e=>{onBrowse();setSearch(e.target.value);}} onKeyDown={e=>{if(e.key==='Escape'&&search&&!e.nativeEvent.isComposing){onBrowse();setSearch('');}}} placeholder={en?'Search':'搜索作品'} aria-label={en?'Search works':'搜索作品'}/></label>
      <div className="unified-actions" ref={setActionsHost}>
        {filter==='all'&&<Button glass="action" kind="primary" icon={<Plus size={15}/>} disabled={lighting.transitionBusy} onClick={()=>setNewOpen(true)}>{en?'New work':'新建作品'}</Button>}
      </div>
    </div>
    <div className="unified-library-scopes">
      <div className="unified-collection">
        <div className="unified-source lab-segments" role="group" aria-label={en?'Work collection':'作品来源'}><GlassLens value={source}/>{(['presets','saved',...(filter==='music'?['deleted'] as const:[])] as WorkSource[]).map(value=><button key={value} aria-pressed={source===value} onClick={()=>{onBrowse();setSource(value);}}>{value==='saved'?(en?'My works':'我的作品'):value==='presets'?(en?'Presets':'默认预设'):(en?'Recently deleted':'最近删除')}</button>)}</div>
        <span className="library-work-count" role="status" aria-atomic="true">{en?`${count} ${count===1?'work':'works'}`:`${count} 个作品`}</span>
      </div>
      {filter!=='music'&&source!=='deleted'&&<LightingFilters kind={filter==='all'?null:kind} style={style} presets={source==='presets'&&filter==='lighting'} onKind={chooseLighting} onStyle={value=>{onBrowse();setStyle(value);}}/>}
    </div>
    <div className="unified-work-grid">
      {filter!=='music'&&source!=='deleted'&&<Library {...lighting} embedded={{source,search,kind,style,catalog,onResetFilters:resetLightingFilters,onSearch:setSearch,onSource:setSource,renderActions:filter==='lighting'?renderActions:undefined,hideEmpty:true}} editLabel={editLabel} playLabel={lightingAdded?undefined:(en?"Add Lighting Studio & play":"添加灯光创作并播放")} onInspect={setInspect}/>}
      <MusicWorks source={source} search={search} visible={filter!=='lighting'} blocked={Boolean(lighting.transitionBusy)} renderActions={filter==='music'?renderActions:undefined} added={musicAdded} onEdit={onMusicEdit} onCount={setMusicCount}/>
    </div>
    {!count&&<div className="unified-empty"><FolderOpen size={32} strokeWidth={1.2}/><h2>{en?(filtered?'No matching works':'Your next creation starts here'):(filtered?'没有找到匹配的作品':'从你的下一份创作开始')}</h2><p>{filtered?(en?'Try another type or search term.':'试试其他分类或关键词。'):(en?'Save lighting or music and it will appear here.':'保存灯光或演奏后，作品就会出现在这里。')}</p>{filtered&&<Button onClick={()=>{onBrowse();setSearch('');resetLightingFilters();}}>{en?'Clear filters':'清除筛选'}</Button>}</div>}
    {newOpen&&<Modal title={en?'What would you like to create?':'想创作什么？'} onClose={()=>setNewOpen(false)} width={460}><div className="unified-new"><button onClick={()=>{setNewOpen(false);lighting.onNew();}}><Lightbulb size={24}/><strong>{en?'Lighting':'灯光作品'}</strong><span>{en?'Patterns, animations and key effects':'图案、动画与按键灯效'}</span></button><button onClick={newMusic}><Music2 size={24}/><strong>{en?'Music':'演奏作品'}</strong><span>{en?'Melodies, drums and audio clips':'旋律、鼓点与声音片段'}</span></button></div></Modal>}
    {inspect&&<Modal title={displayPresetName(inspect.name,tr)} width={560} onClose={()=>setInspect(null)} footer={<><Button kind="ghost" onClick={()=>setInspect(null)}>{en?'Close':'关闭'}</Button><Button kind="primary" disabled={lighting.transitionBusy} onClick={()=>{setInspect(null);lighting.onLoad(inspect);}}>{inspect.audio?(en?'Rhythm settings':'律动设置'):editLabel}</Button></>}><div className="unified-lighting-detail"><PresetKeyboard preset={inspect} layout={lighting.layout} active={Boolean(inspect.audio)}/><p>{lightingKindLabel(lightingPresetKind(inspect),en)}{inspect.audio&&(en?' · Sample beat':' · 模拟节拍')}</p></div></Modal>}
  </section>;
}
