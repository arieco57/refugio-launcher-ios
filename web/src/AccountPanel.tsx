import { useEffect, useState, type FormEvent } from 'react'
import { native, type RefugioAccount } from './native'

const primary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg bg-accent px-5 text-sm font-bold text-[#102217] disabled:opacity-50'
const secondary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg border border-[#496253] px-4 text-sm font-semibold hover:bg-[#26382c] disabled:opacity-50'
const label = 'grid gap-1.5 text-sm font-semibold'
const plain = { autoCapitalize: 'none', autoCorrect: 'off', spellCheck: false } as const

export type AccountMode = 'login' | 'register' | 'recover'

// The Refugio account (the one Black Ops III already used): sign in, create it, or get a new password by email
export default function AccountPanel({ account, start, onDone }: { account: RefugioAccount; start: AccountMode; onDone: () => void }) {
  const [mode, setMode] = useState<AccountMode>(start)
  const [user, setUser] = useState('')
  const [password, setPassword] = useState('')
  const [repeat, setRepeat] = useState('')
  const [email, setEmail] = useState('')
  const [code, setCode] = useState('')

  useEffect(() => { native.account({ action: 'clear' }) }, [])
  const change = (next: AccountMode) => { native.account({ action: 'clear' }); setMode(next); setPassword(''); setRepeat('') }

  if (account.loggedIn) return <div className="step grid justify-items-center gap-3 py-3 text-center">
    <svg className="check" viewBox="0 0 52 52" aria-hidden="true"><circle cx="26" cy="26" r="24"/><path d="m15 27 8 8 15-17"/></svg>
    <p className="text-lg font-bold">¡Hola, {account.name}!</p>
    <p className="text-sm text-muted">Es tu cuenta en Refugio y en Black Ops III.</p>
    <button data-nav data-initial type="button" className={primary} onClick={onDone}>Continuar</button>
  </div>

  if (account.busy) return <div key="busy" className="step grid justify-items-center gap-3 py-5 text-center">
    <span aria-hidden="true" className="spinner"/>
    <p role="status" className="text-sm text-muted">Un momento…</p>
  </div>

  const error = account.error && <p role="alert" className="shake span-form text-sm text-[#ffc1b8]">{account.error}</p>
  const send = (event: FormEvent) => {
    event.preventDefault()
    if (mode === 'login') native.account({ action: 'login', user: user.trim(), password })
    else if (mode === 'register') native.account({ action: 'register', user: user.trim(), password, repeat, email: email.trim() })
    else if (account.step === 'code') native.account({ action: 'reset', code: code.trim(), password, repeat })
    else native.account({ action: 'recover', email: email.trim() })
  }
  const nameField = <label className={label}>Nombre de usuario
    <input data-initial className="field" value={user} autoComplete="username" maxLength={15} {...plain} onChange={event => setUser(event.target.value)}/>
  </label>
  const passwordField = (text: string, value: string, set: (value: string) => void) => <label className={label}>{text}
    <input className="field" type="password" value={value} autoComplete={mode === 'login' ? 'current-password' : 'new-password'} onChange={event => set(event.target.value)}/>
  </label>
  const emailField = <label className={label}>Email
    <input className="field" type="email" inputMode="email" value={email} autoComplete="email" {...plain} onChange={event => setEmail(event.target.value)}/>
  </label>

  if (mode === 'register') return <form key="register" className="step steam-form" onSubmit={send}>
    {nameField}
    {emailField}
    {passwordField('Contraseña (6 o más)', password, setPassword)}
    {passwordField('Repetir contraseña', repeat, setRepeat)}
    {error}
    <div className="span-form flex flex-wrap items-center gap-2">
      <button data-nav type="submit" className={primary} disabled={!user.trim() || !email || !password || !repeat}>Crear cuenta</button>
      <button data-nav type="button" className={secondary} onClick={() => change('login')}>Ya tengo cuenta</button>
    </div>
  </form>

  if (mode === 'recover') return <form key={`recover-${account.step}`} className="step steam-form" onSubmit={send}>
    {account.step === 'code' ? <>
      <p className="span-form text-sm text-muted">Revisá tu email (y el spam). Si te llegó un link, no lo abras: copialo y pegalo acá.</p>
      <label className={`${label} span-form`}>Código o link del email
        <input data-initial className="field" value={code} {...plain} onChange={event => setCode(event.target.value)}/>
      </label>
      {passwordField('Contraseña nueva', password, setPassword)}
      {passwordField('Repetir contraseña', repeat, setRepeat)}
    </> : <>
      <p className="span-form text-sm text-muted">Te mandamos un email para elegir una contraseña nueva.</p>
      <div className="span-form">{emailField}</div>
    </>}
    {error}
    <div className="span-form flex flex-wrap items-center gap-2">
      <button data-nav type="submit" className={primary} disabled={account.step === 'code' ? !code || !password || !repeat : !email}>{account.step === 'code' ? 'Cambiar contraseña' : 'Enviar email'}</button>
      <button data-nav type="button" className={secondary} onClick={() => change('login')}>Volver</button>
    </div>
  </form>

  return <form key="login" className="step steam-form" onSubmit={send}>
    {nameField}
    {passwordField('Contraseña', password, setPassword)}
    {error}
    <div className="span-form flex flex-wrap items-center gap-2">
      <button data-nav type="submit" className={primary} disabled={!user.trim() || !password}>Entrar</button>
      <button data-nav type="button" className={secondary} onClick={() => change('register')}>Crear cuenta</button>
      <button data-nav type="button" className="min-h-11 px-2 text-sm font-semibold text-accent" onClick={() => change('recover')}>Olvidé mi contraseña</button>
    </div>
    <p className="span-form text-xs text-muted">Si ya tenías cuenta de Black Ops III, es la misma.</p>
  </form>
}
