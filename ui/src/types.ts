import type {AirPaintMotion, AirPaintRange} from '../../shared/air-paint-motion.mjs';
import type {AmbientLightingSettings,AmbientLightingState} from '../../shared/ambient-lighting.mjs';
import {blank} from '../../shared/layout.mjs';
import type {KeyboardModel} from '../../shared/layout.mjs';
export type Key = {
  index: number;
  code: string;
  label: string;
  x: number;
  y: number;
  w: number;
  h: number;
};
export type Direction = "left" | "right" | "up" | "down";
export type StudioMode = "paint" | "animation" | "trigger" | "game";
export const STUDIO_MODES: { id: StudioMode; label: string }[] = [
  { id: "paint", label: "绘制" },
  { id: "animation", label: "动画" },
  { id: "trigger", label: "按键触发" },
  { id: "game", label: "游戏" },
];
export type EffectColors = {colorMode?:'single'|'colorful'; color?:string; palette?:string[]};
export type Animation = EffectColors & {
  effect: "static" | "move" | "pulse" | "wave" | "frames";
  direction: Direction;
  speed: number;
  loop: boolean;
  hueShift?: number;
  colorOverride?: string;
  brightness?: number;
  timing?: 'recorded';
  airPaint?: AirPaintMotion;
  frameBlend?: true;
  frames?: { colors: string[]; duration: number; airPaintRange?: AirPaintRange }[];
};
export type Scene = {
  id?: string;
  lightingRecipe?: import('../../shared/lighting-recipe.mjs').LightingRecipe;
  modelId?: KeyboardModel;
  name: string;
  colors: string[];
  animation: Animation;
  audio?: import('../../shared/audio-effects.mjs').AudioVisual;
  trigger?: TriggerConfig;
  createdAt?: string;
  updatedAt?: string;
};
export type TriggerConfig = import("../../shared/trigger.mjs").TriggerConfig;
export type TriggerState = {
  armed: boolean;
  flashing: boolean;
  completed: number;
  activeWaves?: number;
  config: TriggerConfig;
  monitor: "global" | "window" | "off";
  warning?: string | null;
};
export type Task = {
  id?: string;
  threadId?: string;
  title?: string;
  name?: string;
  status?: string;
  state?: string;
  project?: string | null;
  cwd?: string | null;
  evidence?: string;
  eventAt?: string | null;
  [key: string]: unknown;
};
export type Shortcut = {
  id?: string;
  action?: string;
  label: string;
  shortcut?: string;
  available?: boolean;
};
export type GameType = "snake" | "whack" | "memory" | "pong";
export type GameState = {
  lossFlashing?: boolean;
  recordWarning?: string | null;
  type?: GameType;
  status: "idle" | "running" | "paused" | "over" | "won";
  score: number;
  bestScore: number;
  speed: number;
  direction?: Direction;
  target?: number | null;
  targetCode?: string | null;
  remainingMs?: number;
  hits?: number;
  misses?: number;
  mistakes?: number;
  padIndices?: number[];
  padCodes?: string[];
  round?: number;
  inputIndex?: number;
  sequenceLength?: number;
  cueIndex?: number | null;
  phase?:
    | "watch"
    | "input"
    | "success"
    | "error"
    | "serve"
    | "rally"
    | "finished";
  leftScore?: number;
  rightScore?: number;
  winner?: "left" | "right" | null;
  paddles?: unknown;
  ball?: unknown;
  serveRemainingMs?: number;
};
export type AppState = {
  layout?: Key[];
  layoutRevision?: string;
  audio?: import("./AudioPanel").AudioState;
  bluetooth?: {connected:boolean;status:'connected'|'disconnected'|'ambiguous'|'unavailable';count:number;error:string|null};
  ambientLighting?: AmbientLightingState;
  lightPower?: {sleeping:boolean;reason:"duration"|"idle"|null;remainingMs:number|null;idleMs:number;systemIdleAvailable:boolean|null};
  connectionWake?: {active:boolean;status:string;elapsedMs:number;durationMs:number;sessionId:string|null};
  firmware?: {
    latestSupported?:boolean|null;
    pairedReceiverUpdate?:boolean;
    releaseNotes?:Record<string,string[]>|null;
    modelId?: KeyboardModel | null;
    modelName?: string;
    minimumRequired?: string | null;
    latestConfirmed?: boolean;
    hasChecked?: boolean;
    updateAvailable?: boolean;
    updateRequired?: boolean;
    upgradeRecommended?: boolean;
    perKeyReady?: boolean;
    functionKeysReady?: boolean;
    firmwareDetectionAvailable?: boolean;
    status: "disconnected" | "checking" | "unavailable" | "unknown" | "updateAvailable" | "newer" | "current";
    current: string | null;
    latest: string | null;
    checking: boolean;
    stale: boolean;
    checkedAt: number | null;
    error: string | null;
    updateUrl: string;
    compatible: boolean;
    verifiedVersion: string | null;
  };
  device: {
    keyRecovery?: {status:'none'|'active'|'confirmationRequired'|'blocked';errorCode?:string|null;error?:string|null;pending:boolean;blocking:boolean;requiresSameKeyboardConfirmation?:boolean;ownsCurrentHandle?:boolean;unownedHistory?:boolean};
    unownedFunctionKeyHistory?:boolean;
    connected: boolean;
    identified?: boolean;
    firmwareDetectionAvailable?: boolean;
    readOnly?: boolean;
    connectionSessionId?: string;
    keycaps?: {region:string|null; source:'model'|'usb'|'saved'|'session'|'unknown'}|null;
    lightingProfile?: number;
    connection?: {status:"ready"|"paused"|"waiting"|"reconnecting"|"attention"|"updateRequired";attempts:number};
    armed: boolean;
    modelId?: KeyboardModel;
    model?: string;
    keyLedCount?: number;
    capabilities?: {perKey?: boolean; stockEffects?: boolean; functionKeyAdaptation?: boolean; [key: string]: unknown};
    firmware?: string;
    ledCount?: number;
    error?: string | null;
    [key: string]: unknown;
  };
  playback: {
    mode: string;
    editorId?: string;
    playing: boolean;
    fps?: number;
    framesSent?: number;
    lastError?: string | null;
  };
  colors: string[];
  scenes: Scene[];
  scenesRevision?: string;
  previewColors?: string[];
  settings: {
    languagePreference?: "system" | "zh-CN" | "en";
    ambientLighting?: AmbientLightingSettings;
    airTopRightModule?: "rotary" | "keycap";
    brightness: number;
    codexEnabled: boolean;
    quotaSideEnabled: boolean;
    slotIds: string[];
    [key: string]: unknown;
  };
  claude?: {
    available: boolean;
    reason?: string | null;
    tasks: Task[];
    slots?: (Task | null)[];
    hooks?: unknown;
    lighting?: unknown;
    taskSource?: unknown;
    quota?: unknown;
    commands?: { id: string; label: string; available?: boolean; reason?: string }[];
    app?: unknown;
    keys?: unknown;
    active?: boolean;
    [key: string]: unknown;
  };
  codex: {
    available: boolean;
    reason?: string;
    tasks: Task[];
    slots?: (Task | string | null)[];
    quota?: unknown;
    updatedAt?: string | number;
    shortcuts?: Shortcut[];
    [key: string]: unknown;
  };
  build?: { version?: string; platform?: string; arch?: string; adhoc: boolean; identity: string; packagedAt: string };
  game: GameState;
  trigger?: TriggerState;
  native?: Record<string, unknown>;
  [key: string]: unknown;
};
export type Command = (body: Record<string, unknown>, options?: {silent?:boolean}) => Promise<unknown>;
export type Notify = (message: string, kind?: "error" | "success") => void;
export const DEFAULT_ANIMATION: Animation = {
  effect: "static",
  direction: "right",
  speed: 4,
  loop: true,
};
export const blankColors = () => blank();
