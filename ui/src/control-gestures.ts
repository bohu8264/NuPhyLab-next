// Drag is independent of the compositor. The existing button remains the only
// place that can change a setting, open an editor, or ask to discard a draft.
export const currentSegment = (root: HTMLElement) => root.querySelector<HTMLButtonElement>(
  ':scope > button:is(.active,.selected,[aria-selected=true],[aria-pressed=true],[aria-current=page])'
)

export function enabled(button: HTMLButtonElement) {
  return button.isConnected && !button.matches(':disabled,[aria-disabled=true],[data-segment-skip]') &&
    !button.closest('[inert],[hidden]')
}

type Drag = {
  track: HTMLElement
  origin: HTMLButtonElement
  down: PointerEvent
  move: (e: PointerEvent) => void
  end: (event: PointerEvent | null, moved: boolean) => void
}

// Never send a second activation from the browser's synthesized click. Wait
// for actual travel before capturing, so a regular tap retains native focus.
export function trackDrag({ track, origin, down, move, end }: Drag) {
  const id = down.pointerId
  let moved = false, done = false
  const change = (e: PointerEvent) => {
    if (e.pointerId !== id) return
    if (!enabled(origin)) return cancel()
    if (!moved && Math.abs(e.clientX - down.clientX) < 3 && Math.abs(e.clientY - down.clientY) < 4) return
    if (!moved && track.hasPointerCapture && !track.hasPointerCapture(id)) {
      try { track.setPointerCapture(id) } catch { /* window listeners still handle release */ }
    }
    moved = true
    move(e)
  }
  const finish = (event: PointerEvent | null) => {
    if (done) return
    done = true
    window.removeEventListener('pointermove', change, true)
    window.removeEventListener('pointerup', up, true)
    window.removeEventListener('pointercancel', interrupted, true)
    window.removeEventListener('blur', cancel)
    window.removeEventListener('keydown', key, true)
    if (moved || !event) {
      const block = (click: MouseEvent) => {
        if (click.detail > 0) { click.preventDefault(); click.stopImmediatePropagation() }
      }
      track.addEventListener('click', block, true)
      const clear = () => {
        track.removeEventListener('click', block, true)
        window.removeEventListener('pointerdown', clear, true)
      }
      window.addEventListener('pointerdown', clear, true)
      window.setTimeout(clear, 400)
    }
    end(event && enabled(origin) ? event : null, moved)
  }
  const cancel = () => finish(null)
  const interrupted = (e: PointerEvent) => { if (e.pointerId === id) cancel() }
  const up = (e: PointerEvent) => { if (e.pointerId === id) finish(e) }
  const key = (e: KeyboardEvent) => { if (e.key === 'Escape') cancel() }
  window.addEventListener('pointermove', change, true)
  window.addEventListener('pointerup', up, true)
  window.addEventListener('pointercancel', interrupted, true)
  window.addEventListener('blur', cancel)
  window.addEventListener('keydown', key, true)
  return cancel
}

export function bindSegmentDrag(root: HTMLElement) {
  let cancel: (() => void) | null = null
  let preview: HTMLButtonElement | null = null
  const pick = (e: PointerEvent) => {
    const box = root.getBoundingClientRect()
    if (e.clientY < box.top - 12 || e.clientY > box.bottom + 12 ||
        e.clientX < box.left - 16 || e.clientX > box.right + 16) return null
    let best: HTMLButtonElement | null = null, distance = Infinity
    for (const button of root.querySelectorAll<HTMLButtonElement>(':scope > button')) {
      const b = button.getBoundingClientRect()
      if (!b.width || !b.height) continue
      const dx = Math.max(0, b.left - e.clientX, e.clientX - b.right)
      const dy = Math.max(0, b.top - e.clientY, e.clientY - b.bottom)
      const d = dx + dy * 4
      if (d < distance) { best = button; distance = d }
    }
    return best && enabled(best) ? best : null
  }
  const mark = (button: HTMLButtonElement | null) => {
    if (preview === button) return
    if (preview) delete preview.dataset.segmentTarget
    preview = button
    if (preview) preview.dataset.segmentTarget = ''
  }
  const start = (down: PointerEvent) => {
    const origin = down.target instanceof Element ? down.target.closest('button') : null
    if (!origin || origin.parentElement !== root || !down.isPrimary || down.button !== 0 ||
        !enabled(origin) || cancel) return
    cancel = trackDrag({track:root, origin, down, move:e=>mark(pick(e)), end:(e,moved)=>{
      cancel = null
      mark(null)
      if (!e || !moved) return
      const dest = pick(e)
      if (!dest || dest === currentSegment(root)) return
      dest.focus({ preventScroll:true })
      dest.click()
    }})
  }
  root.addEventListener('pointerdown', start)
  return () => { root.removeEventListener('pointerdown', start); cancel?.() }
}
