import {isKeyboardModel} from '../../shared/keyboard-models.mjs';
import {getLayoutModel} from '../../shared/layout.mjs';
import {targetsKeyboardOutput} from '../../shared/device-status.mjs';
import {friendlyConnectionError} from './KeyRecoveryPanel';
import { useCallback, useEffect, useRef, useState } from "react";
import type { AppState, Key, Notify } from "./types";
import {nativeCodexRequest} from './codexKeys';
import { setLayoutModel } from "../../shared/layout.mjs";
declare global {
  interface Window {
    __AIR_TOKEN__?: string;
    __AIR_EXITING__?: boolean;
  }
}
async function request(path: string, body?: Record<string, unknown>) {
  if (window.__AIR_EXITING__) throw new Error("软件正在恢复键盘并退出");
  const res = await fetch(path, {
    method: body ? "POST" : "GET",
    headers: {
      "Content-Type": "application/json",
      "X-Air-Token": window.__AIR_TOKEN__ ?? "",
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(12000),
  });
  const value = await res.json();
  if (!res.ok || value.ok === false)
    throw new Error(friendlyConnectionError(value.error || `请求失败 (${res.status})`));
  return value;
}
// Live frames use the authenticated command route without requesting the entire library after every USB write.
export async function sendAirPaintFrame(body: Record<string,unknown>):Promise<{active:boolean}> {
  return (await request("/api/command",{...body,op:'airPaintLive'})).result;
}
export async function readAppState():Promise<AppState> { return request("/api/state"); }

// Fields read by AppHost.applyKeyConfiguration, including the nested binding fields.
// Key activity and diagnostics in the state response do not change native bindings.
const keyConfigFields = ["revision", "setupRevision", "bindingEpoch", "source", "enabled", "bindingScope",
  "bindings", "code", "keyCode", "physicalCodes", "dictationCodes"];
function createKeyConfigSync() {
  let pending: {value: unknown; signature: string} | null = null;
  let confirmed: string | undefined;
  let sending = false;
  let generation = 0;
  const submit = async (keys: unknown) => {
    const value = keys ?? null;
    pending = {value, signature: JSON.stringify(value, keyConfigFields)};
    if (sending) return;
    sending = true;
    try {
      while (pending && !window.__AIR_EXITING__) {
        const next = pending;
        pending = null;
        if (next.signature === confirmed) continue;
        const started = generation;
        // A rejected/missing bridge or unexpected reply is retried on a fresh poll.
        // AppHost also polls the authoritative config independently every 500 ms.
        const reply = await nativeCodexRequest({kind: "config", value: next.value}).catch(() => null);
        if (started === generation) confirmed = reply?.result === true ? next.signature : undefined;
      }
    } finally {
      sending = false;
    }
  };
  const reset = () => { generation++; pending = null; confirmed = undefined; };
  return {submit, reset};
}

export function useAirApi(notify: Notify, showLiveFrames = true) {
  const [state, setState] = useState<AppState | null>(null);
  const [layout, setLayout] = useState<Key[]>([]);
  const [serviceError, setServiceError] = useState("");
  const [exiting, setExiting] = useState(Boolean(window.__AIR_EXITING__));
  const mounted = useRef(true);
  const latestState = useRef<AppState | null>(null);
  const liveFrames = useRef(showLiveFrames);
  liveFrames.current = showLiveFrames;
  const refreshId = useRef(0);
  const appliedRefresh = useRef(0);
  const [keyConfig] = useState(createKeyConfigSync);
  const layoutSignature = useRef("");
  const applyLayout = useCallback((keys: Key[], device?: AppState["device"]) => {
    const modelId=device?.modelId;
    const model = isKeyboardModel(modelId) ? modelId : getLayoutModel();
    // Animation thumbnails use the shared module geometry, alongside React.
    if (device?.keycaps || model !== getLayoutModel()) setLayoutModel(model, device?.keycaps?.region, device?.lightingProfile);
    const signature = model + JSON.stringify(keys);
    if (signature !== layoutSignature.current) {
      layoutSignature.current = signature;
      setLayout(keys);
    }
  }, []);
  const refresh = useCallback(async () => {
    if (!mounted.current || window.__AIR_EXITING__) return;
    const id = ++refreshId.current;
    try {
      const previous = latestState.current;
      const works = Array.isArray(previous?.scenes) && previous.scenesRevision;
      const keys = Array.isArray(previous?.layout) && previous.layoutRevision;
      const query = [];
      if (works) query.push("scenesRevision=" + encodeURIComponent(works));
      if (keys) query.push("layoutRevision=" + encodeURIComponent(keys));
      let next = await request(query.length ? "/api/state?" + query.join("&") : "/api/state");
      // An overlapping refresh may have installed a different model already.
      // Reuse only the snapshot whose revision was sent with this request.
      if (works && next.scenesRevision === works && next.scenes === undefined) next.scenes = previous.scenes;
      if (keys && next.layoutRevision === keys && next.layout === undefined) next.layout = previous.layout;
      if ((next.scenesRevision && next.scenes === undefined) ||
          (next.layoutRevision && next.layout === undefined)) next = await readAppState();
      if (mounted.current && !window.__AIR_EXITING__ && id > appliedRefresh.current) {
        appliedRefresh.current = id;
        if (Array.isArray(next.layout) && next.layout !== latestState.current?.layout) applyLayout(next.layout, next.device);
        latestState.current = next;
        setState(next);
        setServiceError("");
        void keyConfig.submit(next.codex?.keys);
      }
    } catch (error) {
      if (mounted.current && !window.__AIR_EXITING__ && id > appliedRefresh.current) {
        appliedRefresh.current = id;
        setServiceError(
          error instanceof Error ? error.message : "本地服务未响应",
        );
        void keyConfig.submit(null);
      }
    }
  }, [applyLayout, keyConfig]);
  useEffect(() => {
    const changed = () => { setExiting(Boolean(window.__AIR_EXITING__)); setServiceError(""); };
    window.addEventListener("nuphylab:shutdown", changed);
    return () => window.removeEventListener("nuphylab:shutdown", changed);
  }, []);
  useEffect(() => {
    mounted.current = !exiting;
    if (exiting) return;
    let active = true;
    let polling = false;
    let timer: ReturnType<typeof setTimeout>;
    const tick = async () => {
      if (!active || polling || window.__AIR_EXITING__) return;
      polling = true;
      await refresh();
      polling = false;
      if (active && !window.__AIR_EXITING__) {
        const gameRunning = latestState.current?.playback.mode === "game" &&
          latestState.current?.game.status === "running";
        const triggerArmed = latestState.current?.playback.mode === "trigger";
        const needsFrames = !document.hidden && liveFrames.current && (gameRunning || triggerArmed || latestState.current?.audio?.active);
        timer = setTimeout(tick, needsFrames ? 50 : 500);
      }
    };
    const onVisibility = () => {
      if (!document.hidden) { clearTimeout(timer); void tick(); }
    };
    document.addEventListener('visibilitychange', onVisibility);
    void tick();
    return () => {
      active = false;
      mounted.current = false;
      appliedRefresh.current = refreshId.current;
      keyConfig.reset();
      document.removeEventListener('visibilitychange', onVisibility);
      clearTimeout(timer);
    };
  }, [refresh, keyConfig, exiting]);
  useEffect(() => {
    let active = true,
      timer: ReturnType<typeof setTimeout>;
    const getLayout = async () => {
      try {
        const value = await request("/api/layout");
        if (active) {
          const current = latestState.current?.layout;
          applyLayout(Array.isArray(current) ? current : Array.isArray(value) ? value : value.keys || [], latestState.current?.device);
        }
      } catch {
        if (active && !window.__AIR_EXITING__) timer = setTimeout(getLayout, 2000);
      }
    };
    void getLayout();
    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [applyLayout]);
  // Capture at render time. Looking up the latest board after an async save,
  // debounce or audio flush would redirect that action to the replacement.
  const session = state?.device.connectionSessionId;
  const command = useCallback(
    async (body: Record<string, unknown>, options?: {silent?:boolean}) => {
      try {
        const scoped = session && targetsKeyboardOutput(body.op) && body.connectionSessionId === undefined
          ? {...body, connectionSessionId:session} : body;
        const value = await request("/api/command", scoped);
        await refresh();
        return value.result;
      } catch (error) {
        if (!window.__AIR_EXITING__ && !options?.silent) notify(error instanceof Error ? error.message : "操作失败");
        throw error;
      }
    },
    [notify, refresh, session],
  );
  return { state, layout, serviceError, command, refresh, readState:readAppState, exiting };
}
export function exportScenes(scenes: unknown, name: string) {
  const blob = new Blob(
    [JSON.stringify({ format: "air-studio", version: 1, scenes }, null, 2)],
    { type: "application/json" },
  );
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement("a");
  anchor.href = url;
  anchor.download = name;
  anchor.click();
  setTimeout(() => URL.revokeObjectURL(url), 10000);
}
