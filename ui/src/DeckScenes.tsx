import {useState} from 'react';
import {Copy,FolderOpen,Plus,Star,Trash2} from 'lucide-react';
import {freshID,type DeckTools,type DeckScene,type Edit} from './deck-types';

const defaultScene:DeckScene={name:'',apps:[],columns:3,mode:'temporary',favorite:false};
export function DeckScenes({tools}:{tools:DeckTools}) {
  const {state,edit,call,en,report}=tools;
  const t=(zh:string,english:string)=>en?english:zh;
  const config=state.config;
  const [editing,setEditing]=useState<{id:string;draft:DeckScene}|null>(null);
  const [template,setTemplate]=useState('office');
  const names=Object.entries(config.scenes).sort(([,a],[,b])=>Number(b.favorite)-Number(a.favorite)||a.name.localeCompare(b.name));
  const setting=(id:string,value:string)=>({kind:'setting',id,value});
  const templates:Record<string,{name:string;actions:string[];apps?:string[]}>={
    office:{name:t('日常办公','Everyday work'),actions:['mic','screenshot','left','right','settings']},
    design:{name:t('设计工作','Design'),actions:['screenshot','pick','center','left','right']},
    ai:{name:t('AI 工作','AI work'),actions:['assistant','screen','clipboard','commands','voice']},
    music:{name:t('音乐','Music'),actions:['play','previous','next','musicInfo','volumeUp','volumeDown']}
  };
  async function useTemplate(){
    const v=templates[template],id=freshID('scene');
    const changes:Edit[]=[{kind:'scene',id,name:v.name,mode:'continuous',columns:3}];
    v.actions.forEach((action,i)=>changes.push({kind:'card',id:id+'-'+action,action,scene:id,scope:'scene',order:i,notch:i<2?'scene':'none'}));
    await edit(changes,true);
  }
  return <section className="deck-stack">
    <div className="deck-box"><div className="deck-line"><label>{t('按前台应用切换','Switch with frontmost app')}</label><input type="checkbox" checked={config.auto} onChange={e=>void edit([setting('auto',String(e.target.checked))])}/></div>
    <div className="deck-line"><label>{t('锁定所选场景','Lock selected scene')}</label><input type="checkbox" checked={config.locked} onChange={e=>void edit([setting('locked',String(e.target.checked)),setting('selected',state.scene)])}/></div>
    <div className="deck-line"><label>{t('顶部显示场景卡片','Show scene cards at the notch')}</label><input type="checkbox" checked={config.dynamicNotch} onChange={e=>void edit([setting('dynamicNotch',String(e.target.checked))])}/></div>
    <label className="deck-line">{t('默认场景','Default scene')}<select value={config.defaultScene} onChange={e=>void edit([setting('default',e.target.value)])}>{names.map(([id,s])=><option key={id} value={id}>{s.name||t('默认','Default')}</option>)}</select></label></div>
    <div className="deck-row"><h3>{t('我的场景','My scenes')}</h3><button onClick={()=>setEditing({id:freshID('scene'),draft:{...defaultScene}})}><Plus size={15}/>{t('新建场景','New scene')}</button></div>
    <div className="deck-box">{names.map(([id,scene])=><div className="deck-line" key={id}>
      <div><button className="deck-text" onClick={()=>setEditing({id,draft:{...scene,apps:[...scene.apps]}})}>{scene.name||t('默认场景','Default scene')}</button>
      <small>{[state.scene===id?t('当前场景','Current scene'):'',...scene.apps].filter(Boolean).join(' · ')}</small></div>
      <div className="deck-inline"><button onClick={()=>void edit([setting('selected',id),setting('locked','true')])}>{t('切换并锁定','Switch and lock')}</button>
      <button title={t('收藏','Favorite')} aria-pressed={scene.favorite} onClick={()=>void edit([{kind:'scene',id,favorite:!scene.favorite}])}><Star size={15} className={scene.favorite?'marked-outline':undefined}/></button>
      <button title={t('复制场景','Duplicate scene')} onClick={()=>void edit([{kind:'duplicateScene',id:freshID('scene'),value:id,name:(scene.name||t('默认','Default'))+' (2)'}],true)}><Copy size={15}/></button>
      {id!=='default'&&<button title={t('删除场景','Delete scene')} onClick={()=>void edit([{kind:'removeScene',id}],true)}><Trash2 size={15}/></button>}</div></div>)}</div>
    {editing&&<form className="deck-editor" onSubmit={async e=>{e.preventDefault();if(await edit([{kind:'scene',id:editing.id,...editing.draft}]))setEditing(null)}}>
      <h3>{t('场景设置','Scene settings')}</h3><label>{t('场景名称','Name')}<input autoFocus maxLength={80} value={editing.draft.name} onChange={e=>setEditing({...editing,draft:{...editing.draft,name:e.target.value}})}/></label>
      <div className="deck-pair"><label>{t('面板模式','Panel mode')}<select value={editing.draft.mode} onChange={e=>setEditing({...editing,draft:{...editing.draft,mode:e.target.value}})}><option value="temporary">{t('执行后收起','Close after an action')}</option><option value="continuous">{t('连续操作','Stay open')}</option><option value="pinned">{t('固定位置','Pin to desktop')}</option></select></label>
      <label>{t('布局列数','Columns')}<select value={editing.draft.columns} onChange={e=>setEditing({...editing,draft:{...editing.draft,columns:Number(e.target.value)}})}>{[2,3,4,5,6].map(n=><option key={n}>{n}</option>)}</select></label></div>
      <div className="deck-inline">{editing.draft.apps.map(app=><button type="button" key={app} onClick={()=>setEditing({...editing,draft:{...editing.draft,apps:editing.draft.apps.filter(x=>x!==app)}})}>{app} ×</button>)}
        <button type="button" onClick={async()=>{try {const r=await call<{value?:string}>('pickApp');if(r.value&&!editing.draft.apps.includes(r.value))setEditing({...editing,draft:{...editing.draft,apps:[...editing.draft.apps,r.value]}})}catch(e){report(e)}}}><FolderOpen size={15}/>{t('关联应用','Link app')}</button></div>
      <div className="deck-inline"><button className="deck-primary" type="submit">{t('保存场景','Save scene')}</button><button type="button" onClick={()=>setEditing(null)}>{t('取消','Cancel')}</button></div>
    </form>}
    <div className="deck-line deck-box"><label>{t('官方场景模板','Built-in templates')}</label><div className="deck-inline"><select value={template} onChange={e=>setTemplate(e.target.value)}>{Object.entries(templates).map(([id,v])=><option key={id} value={id}>{v.name}</option>)}</select><button onClick={()=>void useTemplate()}>{t('预览模板','Preview template')}</button></div></div>
  </section>
}
