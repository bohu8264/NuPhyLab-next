// D2 returns the light currently visible on the Air75, after firmware dimming.
// Convert it back to a custom-palette input at full brightness so acquiring
// the six function LEDs does not dim the remaining keys a second time.
export function sideIdleFrame({colors,customColorScale = 255}, layout, count, moving = false) {
  if (!Number.isInteger(count) || count < 1 || !Array.isArray(colors) || colors.length < count ||
      ![200,255].includes(customColorScale)) throw new Error('无法读取原有键灯颜色。');
  const keys = layout.filter(key => /^F[1-6]$/.test(key.code)).map(key => key.index);
  if (new Set(keys).size !== 6 || keys.some(index => index < 0 || index >= count))
    throw new Error('无法确认 F1–F6 的灯位。');
  const frame = colors.slice(0,count);
  if (frame.some(color => typeof color !== 'string' || !/^#[0-9a-f]{6}$/i.test(color)))
    throw new Error('键盘返回的原有配色不完整。');
  if (keys.every(index => frame[index] === '#000000') && (!moving || frame.every(color => color === '#000000'))) return null;
  for (const index of keys) frame[index] = '#000000';
  if (customColorScale === 255) return frame;
  return frame.map((color,index) => '#' + [1,3,5].map(start => {
    let channel = parseInt(color.slice(start,start+2),16);
    // The final auxiliary LED also scales its green and blue channels.
    if (index === count - 1 && start !== 1) channel = Math.ceil(channel * 255 / 150);
    return Math.min(255,Math.ceil(channel * 255 / 200)).toString(16).padStart(2,'0');
  }).join(''));
}
