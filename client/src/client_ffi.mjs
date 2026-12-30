// Browser FFI for the Lustre v5 client of Red Tetris Lustre.
// Handles WebSocket lifecycle, Web Audio synthesis + Korobeiniki lookahead,
// keyboard capture, rAF animation loop, localStorage, hash, clipboard, DOM focus/scroll.

const SETTINGS_KEY = 'red-tetris-lustre-settings'

let socket = null
let retryDelay = 500
let audio = null
let tune = null
let heads = []
let conductor = null
let captured = []
const suppressed = new Set()
let rafId = null
let lastFrame = null
let frameCallback = null

export function read_settings_json() {
  try {
    return localStorage.getItem(SETTINGS_KEY) ?? ''
  } catch {
    return ''
  }
}

export function save_settings(json) {
  try {
    localStorage.setItem(SETTINGS_KEY, json)
  } catch {
    // Private browsing: settings last as long as the page.
  }
}

export function read_hash() {
  try {
    return decodeURIComponent(location.hash)
  } catch {
    return ''
  }
}

export function set_hash(hash) {
  history.replaceState(null, '', hash ? `#${hash}` : location.pathname)
}

export function read_origin() {
  return location.origin
}

export function read_window_width() {
  return window.innerWidth
}

export function read_window_height() {
  return window.innerHeight
}

export function read_seed() {
  return Date.now() % 2147483648
}

export function copy_text(text) {
  if (navigator.clipboard) {
    navigator.clipboard.writeText(text).catch(() => prompt('Copy this link:', text))
  } else {
    prompt('Copy this link:', text)
  }
}

export function scroll_to_bottom(id) {
  const el = document.getElementById(id)
  if (el) el.scrollTop = el.scrollHeight
}

export function blur_element(id) {
  const el = document.getElementById(id)
  if (el && typeof el.blur === 'function') el.blur()
}

export function schedule_after(ms, callback) {
  setTimeout(callback, ms)
}

export function setup_runtime(onMessage, onClose, onKeyDown, onKeyUp, onBlur, onResize, onFrame) {
  frameCallback = onFrame

  function connect() {
    const scheme = location.protocol === 'https:' ? 'wss' : 'ws'
    socket = new WebSocket(`${scheme}://${location.host}/ws`)
    socket.onopen = () => {
      retryDelay = 500
    }
    socket.onmessage = ({ data }) => {
      onMessage(data)
    }
    socket.onclose = () => {
      onClose()
      setTimeout(connect, retryDelay)
      retryDelay = Math.min(2 * retryDelay, 8000)
    }
  }
  connect()

  function isCaptured(event) {
    const elsewhere =
      event.ctrlKey ||
      event.altKey ||
      event.metaKey ||
      Boolean(event.target && event.target.matches && event.target.matches('input, textarea, select'))
    return captured.includes('*') || (captured.includes(event.code) && !elsewhere)
  }

  window.addEventListener(
    'keydown',
    (event) => {
      if (isCaptured(event)) {
        event.preventDefault()
        suppressed.add(event.code)
      }
      const tag = event.target && event.target.tagName ? event.target.tagName : ''
      const meantElsewhere =
        tag === 'INPUT' ||
        tag === 'TEXTAREA' ||
        tag === 'SELECT' ||
        event.ctrlKey ||
        event.altKey ||
        event.metaKey
      onKeyDown(event.code, Boolean(event.repeat), Boolean(meantElsewhere))
    },
    { capture: true },
  )

  window.addEventListener(
    'keyup',
    (event) => {
      if (suppressed.delete(event.code)) event.preventDefault()
      onKeyUp(event.code)
    },
    { capture: true },
  )

  window.addEventListener('blur', () => onBlur())
  window.addEventListener('resize', () => onResize(window.innerWidth, window.innerHeight))
  window.addEventListener('hashchange', () => location.reload())
}

export function ws_send(jsonText) {
  if (!socket || socket.readyState !== WebSocket.OPEN) return
  socket.send(jsonText)
}

export function set_captured_keys(codes) {
  captured = codes.toArray ? codes.toArray() : Array.from(codes)
}

export function set_animating(active) {
  if (active && rafId === null) {
    lastFrame = null
    const tick = (now) => {
      const delta = lastFrame === null ? 16.0 : now - lastFrame
      lastFrame = now
      rafId = requestAnimationFrame(tick)
      if (frameCallback) frameCallback(delta)
    }
    rafId = requestAnimationFrame(tick)
  } else if (!active && rafId !== null) {
    cancelAnimationFrame(rafId)
    rafId = null
    lastFrame = null
  }
}

export function unlock_audio() {
  if (!audio) {
    const AudioCtx = window.AudioContext || window.webkitAudioContext
    if (!AudioCtx) return null
    audio = new AudioCtx()
  }
  if (audio.state === 'suspended') audio.resume()
  return audio
}

function playOneTone(ctx, wave, frequency, glideTo, volume, duration, start) {
  const oscillator = ctx.createOscillator()
  oscillator.type = wave
  oscillator.frequency.setValueAtTime(frequency, start)
  if (glideTo !== null && glideTo !== undefined) {
    oscillator.frequency.exponentialRampToValueAtTime(glideTo, start + duration)
  }

  const envelope = ctx.createGain()
  envelope.gain.setValueAtTime(0.0001, start)
  envelope.gain.linearRampToValueAtTime(volume, start + 0.008)
  envelope.gain.exponentialRampToValueAtTime(0.0001, start + duration)

  oscillator.connect(envelope).connect(ctx.destination)
  oscillator.start(start)
  oscillator.stop(start + duration + 0.02)
}

export function play_tone_js(wave, frequency, hasGlide, glideTo, volume, delay, duration) {
  const ctx = unlock_audio()
  if (!ctx) return
  playOneTone(ctx, wave, frequency, hasGlide ? glideTo : null, volume, duration, ctx.currentTime + delay)
}

const LOOKAHEAD = 0.22

export function start_music_js(bpm, volume, voicesJson) {
  const next = { bpm, volume, voices: JSON.parse(voicesJson) }
  if (!tune) {
    const ctx = unlock_audio()
    if (!ctx) return
    const start = ctx.currentTime + 0.06
    heads = next.voices.map(() => ({ index: 0, due: start }))
    conductor = setInterval(scheduleNotes, 60)
  }
  tune = next
}

export function stop_music_js() {
  if (conductor !== null) {
    clearInterval(conductor)
    conductor = null
  }
  tune = null
}

function scheduleNotes() {
  if (!audio || !tune) return
  const now = audio.currentTime
  tune.voices.forEach(({ wave, volume, gate, notes }, voice) => {
    const head = heads[voice]
    while (head.due < now + LOOKAHEAD) {
      const [frequency, beats] = notes[head.index]
      const length = (beats * 60) / tune.bpm
      if (frequency > 0 && head.due >= now) {
        playOneTone(audio, wave, frequency, null, volume * tune.volume, length * gate, head.due)
      }
      head.due += length
      head.index = (head.index + 1) % notes.length
    }
  })
}
