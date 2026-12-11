import { useState, type FormEvent } from 'react'
import { native, type SteamAccount } from './native'

const primary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg bg-accent px-5 text-sm font-bold text-[#102217] disabled:opacity-50'
const secondary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg border border-[#496253] px-4 text-sm font-semibold hover:bg-[#26382c] disabled:opacity-50'

function QrCode({ rows }: { rows: string }) {
  const lines = rows.split(',')
  let path = ''
  lines.forEach((line, y) => { for (let x = 0; x < line.length; x++) if (line[x] === '1') path += `M${x} ${y}h1v1h-1z` })
  return <div className="qr-frame">
    <svg viewBox={`0 0 ${lines[0].length} ${lines.length}`} shapeRendering="crispEdges" role="img" aria-label="Código QR para iniciar sesión"><rect width="100%" height="100%" fill="#fff"/><path d={path} fill="#000"/></svg>
    <span aria-hidden="true" className="qr-scan"/>
  </div>
}

const Spinner = () => <span aria-hidden="true" className="spinner"/>

// Steam sign-in, all of it on this screen: account and password or a QR code, then whatever Steam Guard asks for
export default function SteamPanel({ steam, onDone }: { steam: SteamAccount; onDone: () => void }) {
  const [user, setUser] = useState('')
  const [password, setPassword] = useState('')
  const [code, setCode] = useState('')
  const [visible, setVisible] = useState(false)

  function enter(event: FormEvent) {
    event.preventDefault()
    if (!user.trim() || !password) return
    native.steamLogin(user, password)
    setPassword('')
  }

  if (steam.loggedIn) return <div className="step grid justify-items-center gap-3 py-3 text-center">
    <svg className="check" viewBox="0 0 52 52" aria-hidden="true"><circle cx="26" cy="26" r="24"/><path d="m15 27 8 8 15-17"/></svg>
    <p className="text-lg font-bold">¡Listo{steam.name ? `, ${steam.name}` : ''}!</p>
    <p className="text-sm text-muted">{steam.status}</p>
    <button data-nav data-initial type="button" className={primary} onClick={onDone}>Continuar</button>
  </div>

  if (steam.prompt === 'qr' && steam.qr) return <div key="qr" className="step steam-qr">
    <QrCode rows={steam.qr}/>
    <div className="grid content-start gap-2 text-sm">
      <ol className="steam-steps">
        <li>Abrí la app de Steam en otro dispositivo.</li>
        <li>Entrá a Steam Guard y tocá el escáner de QR.</li>
        <li>Escaneá este código y aprobá.</li>
      </ol>
      <p className="text-muted">Tu contraseña no pasa por esta app.</p>
      <button data-nav type="button" className={`${secondary} w-fit`} onClick={native.steamCancel}>Cancelar</button>
    </div>
  </div>

  if (steam.prompt === 'code') return <form key="code" className="step grid justify-items-center gap-3 text-center" onSubmit={event => { event.preventDefault(); if (code.trim()) { native.steamCode(code); setCode('') } }}>
    <p className="text-lg font-bold">Steam Guard</p>
    <p className="text-sm text-muted">{steam.promptText}</p>
    <input data-initial autoFocus className="field code-field" aria-label="Código de Steam Guard" value={code} maxLength={5} autoCapitalize="characters" autoComplete="one-time-code" spellCheck={false} onChange={event => setCode(event.target.value.toUpperCase())}/>
    <div className="flex gap-2">
      <button data-nav type="submit" className={primary} disabled={code.trim().length < 5}>Confirmar</button>
      <button data-nav type="button" className={secondary} onClick={native.steamCancel}>Cancelar</button>
    </div>
  </form>

  if (steam.prompt === 'confirm') return <div key="confirm" className="step grid justify-items-center gap-3 py-2 text-center">
    <span aria-hidden="true" className="phone-pulse"><span/></span>
    <p className="text-lg font-bold">Aprobá en tu app de Steam</p>
    <p className="text-sm text-muted">Abrí Steam, tocá la notificación de inicio de sesión y volvé acá.</p>
    <button data-nav type="button" className={secondary} onClick={native.steamCancel}>Cancelar</button>
  </div>

  if (steam.busy) return <div key="busy" className="step grid justify-items-center gap-3 py-5 text-center">
    <Spinner/>
    <p role="status" className="text-sm text-muted">{steam.status}</p>
    <button data-nav type="button" className={secondary} onClick={native.steamCancel}>Cancelar</button>
  </div>

  return <form key="form" className="step steam-form" onSubmit={enter}>
    <label className="grid gap-1.5 text-sm font-semibold">Usuario de Steam
      <input data-initial className="field" value={user} autoComplete="username" autoCapitalize="none" autoCorrect="off" spellCheck={false} onChange={event => setUser(event.target.value)}/>
    </label>
    <label className="grid gap-1.5 text-sm font-semibold">Contraseña
      <span className="relative block">
        <input className="field pr-20" type={visible ? 'text' : 'password'} value={password} autoComplete="current-password" onChange={event => setPassword(event.target.value)}/>
        <button type="button" className="absolute inset-y-0 right-0 px-3 text-xs font-bold text-accent" onClick={() => setVisible(!visible)}>{visible ? 'Ocultar' : 'Ver'}</button>
      </span>
    </label>
    {steam.error && <p role="alert" className="shake span-form text-sm text-[#ffc1b8]">{steam.error}</p>}
    <div className="span-form flex flex-wrap items-center gap-2">
      <button data-nav type="submit" className={primary} disabled={!user.trim() || !password}>Entrar</button>
      <button data-nav type="button" className={secondary} onClick={native.steamQr}>Usar código QR</button>
    </div>
    <p className="span-form text-xs text-muted">La contraseña va directo a los servidores de Steam; esta app no la guarda.</p>
  </form>
}
