// The launcher's sounds, synthesised on the spot (no audio files): short, soft, and all in the same key.
export type Sound = 'tap' | 'move' | 'tab' | 'open' | 'close' | 'on' | 'off' | 'next' | 'refresh' | 'download' | 'success' | 'done' | 'error' | 'launch' | 'hello'

let context: AudioContext | null = null
let output: GainNode | null = null
let enabled = (() => { try { return JSON.parse(localStorage.getItem('sounds') ?? 'true') !== false } catch { return true } })()

export const soundsOn = () => enabled
export function setSounds(value: boolean) {
  enabled = value
  localStorage.setItem('sounds', JSON.stringify(value))
}

function audio() {
  if (!context) {
    context = new AudioContext()
    output = context.createGain()
    output.gain.value = .55
    output.connect(context.destination)
    // nothing keeps running behind a game
    document.addEventListener('visibilitychange', () => { if (document.hidden) void context?.suspend() })
  }
  if (context.state === 'suspended') void context.resume()
  return context
}

type Note = { at?: number; length?: number; level?: number; wave?: OscillatorType; to?: number }

function note(frequency: number, { at = 0, length = .09, level = .2, wave = 'sine', to }: Note = {}) {
  const ctx = audio()
  const start = ctx.currentTime + at
  const oscillator = ctx.createOscillator()
  const gain = ctx.createGain()
  oscillator.type = wave
  oscillator.frequency.setValueAtTime(frequency, start)
  if (to) oscillator.frequency.exponentialRampToValueAtTime(to, start + length)
  gain.gain.setValueAtTime(.0001, start)
  gain.gain.exponentialRampToValueAtTime(level, start + .008)
  gain.gain.exponentialRampToValueAtTime(.0001, start + length)
  oscillator.connect(gain).connect(output!)
  oscillator.start(start)
  oscillator.stop(start + length + .02)
}

// a breath of filtered noise that sweeps up or down
function swish(from: number, to: number, length: number, level: number, at = 0) {
  const ctx = audio()
  const start = ctx.currentTime + at
  const buffer = ctx.createBuffer(1, Math.ceil(ctx.sampleRate * length), ctx.sampleRate)
  const data = buffer.getChannelData(0)
  for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1
  const source = ctx.createBufferSource()
  source.buffer = buffer
  const filter = ctx.createBiquadFilter()
  filter.type = 'bandpass'
  filter.Q.value = 1.4
  filter.frequency.setValueAtTime(from, start)
  filter.frequency.exponentialRampToValueAtTime(to, start + length)
  const gain = ctx.createGain()
  gain.gain.setValueAtTime(.0001, start)
  gain.gain.exponentialRampToValueAtTime(level, start + length * .4)
  gain.gain.exponentialRampToValueAtTime(.0001, start + length)
  source.connect(filter).connect(gain).connect(output!)
  source.start(start)
}

const chord = (frequencies: number[], step: number, options: Note) => frequencies.forEach((f, i) => note(f, { ...options, at: (options.at ?? 0) + i * step }))

const sounds: Record<Sound, () => void> = {
  tap: () => { note(660, { length: .07, level: .22, wave: 'triangle' }); note(1320, { length: .04, level: .06 }) },
  move: () => note(880, { length: .045, level: .1, wave: 'triangle' }),
  tab: () => { note(523, { length: .07, wave: 'triangle' }); note(784, { at: .05, length: .1, wave: 'triangle' }) },
  open: () => { swish(500, 2600, .2, .12); note(392, { length: .16, to: 784, level: .14 }) },
  close: () => { swish(2200, 400, .17, .09); note(659, { length: .13, to: 330, level: .12 }) },
  on: () => chord([659, 988], .06, { length: .11, wave: 'triangle' }),
  off: () => chord([740, 494], .06, { length: .11, wave: 'triangle' }),
  next: () => { swish(900, 1900, .12, .06); note(587, { length: .06, level: .1, wave: 'triangle' }) },
  refresh: () => chord([523, 659, 784], .07, { length: .09, level: .13 }),
  download: () => { note(784, { length: .22, to: 262, level: .18, wave: 'triangle' }); note(523, { at: .2, length: .16, level: .16 }) },
  success: () => chord([523, 659, 784, 1047], .085, { length: .28, level: .17, wave: 'triangle' }),
  done: () => { chord([392, 523, 659, 784], .09, { length: .2, level: .18, wave: 'triangle' }); chord([1047, 1319, 1568], 0, { at: .4, length: .6, level: .09 }) },
  error: () => { note(220, { length: .16, level: .2, wave: 'square' }); note(165, { at: .13, length: .26, level: .18, wave: 'square' }) },
  launch: () => { swish(200, 5000, .75, .2); note(131, { length: .75, to: 1047, level: .16, wave: 'sawtooth' }); chord([523, 784, 1047], 0, { at: .6, length: .5, level: .12 }) },
  hello: () => { swish(300, 2400, .5, .07); chord([262, 392, 523, 784], .12, { at: .12, length: .55, level: .13 }) },
}

export function play(sound: Sound) {
  if (!enabled) return
  try { sounds[sound]() } catch { /* no audio on this device: stay quiet */ }
}
