import { useEffect, useState } from 'react'

// The phone side (com.refugio.LauncherActivity's bridge). In a desktop browser there is none: sample data.
export type Job = { active: boolean; failed?: boolean; percent: number; status: string }
// modes: a game that can be started in more than one way (iOS: Black Ops' Zombies / Multiplayer)
export type Local = { installed: boolean; update?: boolean; compatible?: boolean; reason?: string; version?: string; job?: Job; modes?: { id: string; name: string }[] }
export type Project = {
  id: string
  name: string
  kind: 'steam' | 'apk'
  state: 'jugable' | 'beta' | 'alfa'
  label: string
  description: string
  art?: string
  steamAppId?: number
  url?: string
  version?: string
  published?: string
  releaseName?: string
  apkSize?: number
  // a Steam game: whether it is in the account (missing while Steam has not said), and what installing takes
  owned?: boolean
  downloadNote?: string
  local: Local
}
export type SteamAccount = {
  loggedIn: boolean; busy: boolean; owns: boolean; status: string; name: string; online: string[]; playing: string[]
  error: string
  prompt: '' | 'qr' | 'code' | 'confirm'
  promptText: string
  qr: string
}
export type SteamInfo = {
  name: string
  description: string
  header: string
  developers?: string[]
  released?: string
  genres: string[]
  screenshots: string[]
  metacritic?: number
}
// the Refugio account (Black Ops III's too). step 'code': a recovery email was sent
export type RefugioAccount = { loggedIn: boolean; name: string; busy: boolean; error: string; step: '' | 'code' }
export type AccountAction =
  | { action: 'login'; user: string; password: string }
  | { action: 'register'; user: string; password: string; repeat: string; email: string }
  | { action: 'recover'; email: string }
  | { action: 'reset'; code: string; password: string; repeat: string }
  | { action: 'logout' | 'clear' }
// platform and swapAB are only set by the iOS app
export type State = { platform?: 'ios'; swapAB?: boolean; account: RefugioAccount; projects: Project[]; steam: SteamAccount; info: Record<string, SteamInfo>; loading: boolean; error: string }

type Bridge = {
  state(): string
  refresh(): void
  steamLogin(user: string, password: string): void
  steamCode(code: string): void
  steamCancel(): void
  steamQr(): void
  steamLogout(): void
  install(id: string): void
  play(id: string): void
  uninstall(id: string): void
  open(url: string): void
  account(json: string): void
  swapAB(on: string): void
}

declare global {
  interface Window { Refugio?: Bridge; refugioBack?: () => boolean; refugioPad?: (action: string) => void }
}

const sample: State = {
  account: { loggedIn: false, name: '', busy: false, error: '', step: '' },
  loading: false,
  error: '',
  info: {},
  steam: { loggedIn: false, busy: false, owns: false, status: 'Sin iniciar sesión', name: '', online: [], playing: [], error: '', prompt: '', promptText: '', qr: '' },
  projects: [
    { id: 'stickfight', name: 'Stick Fight: The Game', kind: 'steam', state: 'beta', label: 'Steam', description: 'El juego de Steam en tu teléfono.', steamAppId: 674940, local: { installed: false, compatible: true } },
    { id: 'bo3-recomp', name: 'Black Ops III', kind: 'apk', state: 'alfa', label: 'Recomp', description: 'Black Ops III recompilado.', version: 'v0.2.0', apkSize: 42918466, local: { installed: true } },
  ],
}

const bridge = () => window.Refugio
export const native: Omit<Bridge, 'state' | 'account' | 'swapAB'> & { account(action: AccountAction): void; swapAB(on: boolean): void } = {
  account: action => bridge()?.account(JSON.stringify(action)),
  swapAB: on => bridge()?.swapAB(on ? '1' : '0'),
  refresh: () => bridge()?.refresh(),
  steamLogin: (user, password) => bridge()?.steamLogin(user, password),
  steamCode: code => bridge()?.steamCode(code),
  steamCancel: () => bridge()?.steamCancel(),
  steamQr: () => bridge()?.steamQr(),
  steamLogout: () => bridge()?.steamLogout(),
  install: id => bridge()?.install(id),
  play: id => bridge()?.play(id),
  uninstall: id => bridge()?.uninstall(id),
  open: url => bridge() ? bridge()!.open(url) : void window.open(url, '_blank', 'noopener'),
}

function read(): State | null {
  if (!bridge()) return sample
  try { return JSON.parse(bridge()!.state()) as State } catch { return null }
}

export function useRefugio(): State {
  const [state, setState] = useState<State>(() => read() ?? { ...sample, projects: [] })
  useEffect(() => {
    let last = ''
    const id = window.setInterval(() => {
      if (document.hidden) return
      const next = read()
      if (!next) return
      const text = JSON.stringify(next)
      if (text !== last) { last = text; setState(next) }
    }, 700)
    return () => window.clearInterval(id)
  }, [])
  return state
}

export const size = (bytes?: number) => bytes ? `${Math.round(bytes / 1048576)} MB` : ''
