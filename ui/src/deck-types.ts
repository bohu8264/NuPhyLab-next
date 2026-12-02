export type DeckAction={id:string;zh:string;en:string;category:string;icon:string};
export type DeckStep={action:string;argument?:string;wait?:number;continueOnError?:boolean};
export type DeckCard={name:string;action:string;argument:string;icon:string;color:string;scope:string;scene:string;application:string;group:string;notch:string;order:number;size:number;favorite:boolean;steps:DeckStep[];binding?:{code:number;mods:number;mouse?:number}};
export type DeckScene={name:string;apps:string[];mode:string;columns:number;favorite:boolean};
export type DeckCatalog={actions:DeckAction[];inputs:{id:string;name:string}[];outputs:{id:string;name:string}[]};
export type DeckState={
  config:{lights?:{enabled:boolean;mic:string;running:string;done:string;scene:string};cards:Record<string,DeckCard>;scenes:Record<string,DeckScene>;defaultScene:string;selected:string;locked:boolean;auto:boolean;dynamicNotch:boolean};
  artwork?:string;needsRecovery?:boolean;enabled:boolean;revision:number;scene:string;states:Record<string,string>;labels:Record<string,string>;issues:Record<string,string>;
  permission:boolean;listening:boolean;model:string;error:boolean;notice:string;rows:string[];runLog:string[];running:boolean;working:boolean;
  recording:boolean;transcript:string;recent:string[];features:string[];commands:{id:string;name:string}[];works:{id:string;name:string}[];shortcuts:string[];learned:Record<string,string>;
  history:{id:string;time:string;source:string;rows?:string[]}[];pending?:{id:string;rows:string[];warnings:string[]};
};
export type Edit={kind:string;id:string;[key:string]:unknown};
export type DeckTools={
  state:DeckState;catalog:DeckCatalog;en:boolean;busy:boolean;
  call:<T=DeckState>(op:string,fields?:Record<string,unknown>)=>Promise<T>;
  act:(op:string,fields?:Record<string,unknown>)=>Promise<boolean>;
  edit:(edits:Edit[],review?:boolean)=>Promise<boolean>;
  report:(error:unknown)=>void;
};
export const freshID=(prefix:string)=>prefix+'-'+crypto.randomUUID().slice(0,12);
export function cardName(id:string,c:DeckCard,catalog:DeckCatalog,en:boolean) {
  const action=catalog.actions.find(a=>a.id===c.action);
  return c.name || (action?.[en?'en':'zh'] ?? id);
}
export const blankCard=(action='') : DeckCard =>({name:'',action,argument:'',icon:'',color:'',scope:'global',scene:'all',application:'',group:'',notch:'none',order:0,size:1,favorite:false,steps:[]});
