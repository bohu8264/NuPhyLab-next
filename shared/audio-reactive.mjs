import {layout} from './layout.mjs';
import {AudioLightRenderer} from './audio-light-renderer.mjs';
export {DEFAULT_AUDIO,validateAudio,validateAudioFeature} from './audio-light-renderer.mjs';

// The capture session follows the active hardware model. Library previews
// pass their own layout to the same renderer and never open an audio source.
export class AudioReactive extends AudioLightRenderer {
  render(config, now, stale=false) {
    return super.render(config,now,stale,layout);
  }
}
