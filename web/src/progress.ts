import type { Job } from './native'

// What an install is doing, worked out from the progress both phones report: the percentage, and the megabytes
// in the download's text ("123 / 456 MB" on Android, "123 de 456 MB" on iOS).
type Sample = { at: number; percent: number; mb?: number }
type Track = { download: boolean; started: number; total?: number; samples: Sample[] }

const tracks = new Map<string, Track>()
const WINDOW = 90_000     // speed and time left follow the last minute and a half

export function observe(id: string, job: Job | undefined) {
  if (!job?.active) { tracks.delete(id); return }
  const now = Date.now()
  const size = job.status.match(/(\d+)\s*(?:\/|de)\s*(\d+) MB/)
  const download = job.status.startsWith('Descargando')
  const sample: Sample = { at: now, percent: job.percent, mb: size ? Number(size[1]) : undefined }
  let track = tracks.get(id)
  const last = track?.samples[track.samples.length - 1]
  // the download and the conversion count from 0 each
  if (!track || !last || track.download !== download || sample.percent < last.percent) {
    track = { download, started: now, samples: [sample] }
    tracks.set(id, track)
  } else if (sample.percent !== last.percent || sample.mb !== last.mb) {
    track.samples.push(sample)
    while (track.samples.length > 2 && now - track.samples[1].at > WINDOW) track.samples.shift()
  }
  if (size) track.total = Number(size[2])
}

const span = (seconds: number) => {
  if (seconds < 60) return `${Math.max(1, Math.round(seconds))} s`
  const minutes = Math.round(seconds / 60)
  return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${minutes % 60} min`
}
const amount = (mb: number) => mb >= 1024 ? `${(mb / 1024).toFixed(2).replace('.', ',')} GB` : `${mb} MB`

export function details(id: string): { label: string; value: string }[] {
  const track = tracks.get(id)
  if (!track) return []
  const now = Date.now()
  const first = track.samples[0], last = track.samples[track.samples.length - 1]
  const seconds = (now - first.at) / 1000
  const out: { label: string; value: string }[] = []
  let left: number | undefined
  if (track.download && last.mb !== undefined && first.mb !== undefined && track.total) {
    out.push({ label: 'Descargado', value: `${amount(last.mb)} de ${amount(track.total)}` })
    const speed = seconds >= 3 ? (last.mb - first.mb) / seconds : 0
    out.push({ label: 'Velocidad', value: speed > 0 ? `${speed.toFixed(1).replace('.', ',')} MB/s` : 'midiendo…' })
    if (speed > 0) left = (track.total - last.mb) / speed
  } else {
    out.push({ label: 'Avance', value: `${last.percent} de 100%` })
    const rate = seconds >= 10 ? (last.percent - first.percent) / seconds : 0
    if (rate > 0) left = (100 - last.percent) / rate
  }
  out.push({ label: 'Falta', value: left === undefined ? 'calculando…' : `unos ${span(left)}` })
  out.push({ label: 'Lleva', value: span((now - track.started) / 1000) })
  return out
}

// the phone's own text, without the numbers that already have their box
export const plainStatus = (status: string) => status.replace(/\s*\((?:[\d.,]+ MB\/s|falta[^)]*)\)/g, '')
