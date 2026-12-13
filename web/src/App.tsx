import { useEffect, useRef, useState, type CSSProperties, type FormEvent, type ReactNode } from 'react'
import { native, useRefugio, size, type Project, type RefugioAccount, type SteamAccount, type SteamInfo } from './native'
import AccountPanel, { type AccountMode } from './AccountPanel'
import SteamPanel from './SteamPanel'
import { Launching, Particles, Splash, useTouchFeedback } from './effects'
import { play, setSounds, soundsOn } from './sound'
import { details, observe, plainStatus } from './progress'

type IconName = 'refugio' | 'home' | 'grid' | 'settings' | 'arrow' | 'play' | 'plus' | 'close' | 'link' | 'chevron' | 'game' | 'pause' | 'account' | 'download' | 'refresh'

const paths: Record<IconName, ReactNode> = {
  refugio: <><path d="M13.6 5.6H8.1c-2.5 0-4.1 1.5-4.8 4L2 14.8c-.8 3.2 2.3 4.7 4.3 2.8l2.8-2.7h3.8l3.1 2.8c1.6 1.4 3.7.6 4.2-1.1l-3-1.8 1.4-2.2-3.9-1.6 1.2-2.2-3.2-1.2Z" fill="currentColor" stroke="none"/><path d="m17.3 5.5 2.6 1.2-1.5 1.8-1.9-.8Zm3.3 4.1 2 .6-.6 2.2-2.3-.8Zm1.1 4.3 1.3.8-.8 1.3-1.3-.8Z" fill="currentColor" stroke="none"/><path d="M7.8 8.7v4.4m-2.2-2.2H10" stroke="#182c21" strokeWidth="1.45"/></>,
  home: <><path d="m3 10 9-7 9 7v10H3Z"/><path d="M9 20v-7h6v7"/></>,
  grid: <><rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/></>,
  pause: <path d="M9 5v14m6-14v14"/>,
  account: <><circle cx="12" cy="8" r="3.5"/><path d="M4.5 21v-2a7.5 7.5 0 0 1 15 0v2"/></>,
  settings: <><circle cx="12" cy="12" r="3"/><path d="m9 3-.5 2.2-1.7 1-2.2-.7-1.8 3.1L4.5 10v2l-1.7 1.5 1.8 3.1 2.2-.7 1.7 1L9 19h3.6l.5-2.1 1.7-1 2.2.7 1.8-3.1-1.7-1.5v-2l1.7-1.4-1.8-3.1-2.2.7-1.7-1-.5-2.2Z" transform="translate(1 1)"/></>,
  arrow: <><path d="M5 12h14m-6-6 6 6-6 6"/></>,
  play: <path d="m8 5 12 7-12 7Z" fill="currentColor"/>,
  plus: <path d="M12 5v14M5 12h14"/>,
  close: <path d="m6 6 12 12M18 6 6 18"/>,
  link: <><path d="M13 5h6v6m0-6-8 8"/><path d="M10 7H5v12h12v-5"/></>,
  chevron: <path d="m9 6 6 6-6 6"/>,
  download: <path d="M12 4v11m-5-5 5 5 5-5M5 20h14"/>,
  refresh: <><path d="M20 12a8 8 0 1 1-2.3-5.6"/><path d="M20 4v5h-5"/></>,
  game: <><path d="M8 6h8c2.6 0 4.1 1.8 4.6 4.2l1 4.4c.7 3.4-2.3 4.7-4.3 2.7L15 15H9l-2.3 2.3c-2 2-5 .7-4.3-2.7l1-4.4C3.9 7.8 5.4 6 8 6Z"/><path d="M8 9v4m-2-2h4m5-1h.01m3 2h.01"/></>,
}

function Icon({ name, size = 20 }: { name: IconName; size?: number }) {
  return <svg aria-hidden="true" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.65" strokeLinecap="round" strokeLinejoin="round">{paths[name]}</svg>
}

const categories = {
  Juego: { color: '#305b47', icon: 'game' },
  Aplicación: { color: '#3b4367', icon: 'grid' },
  'Sitio web': { color: '#245052', icon: 'link' },
} satisfies Record<string, { color: string; icon: IconName }>
type Category = keyof typeof categories
type Entry = { id: string; name: string; category: Category; url: string }

const community = [
  { name: 'Discord', url: 'https://discord.gg/KK5T2fVcZy', path: 'M19.8 5.8a18.5 18.5 0 0 0-4.6-1.4l-.6 1.1a17 17 0 0 0-5.2 0l-.6-1.1a18 18 0 0 0-4.6 1.4C1.3 10 .5 14 .9 18a18 18 0 0 0 5.7 2.8l1.2-2-1.8-.9.4-.4a13.3 13.3 0 0 0 11.2 0l.5.4-1.9.9 1.2 2a18 18 0 0 0 5.7-2.8c.5-4.6-.8-8.6-3.3-12.2ZM8.3 15.5c-1 0-1.8-.9-1.8-2s.8-2 1.8-2 1.8.9 1.8 2-.8 2-1.8 2Zm7.4 0c-1 0-1.8-.9-1.8-2s.8-2 1.8-2 1.8.9 1.8 2-.8 2-1.8 2Z' },
  { name: 'GitHub', url: 'https://github.com/arieco57', path: 'M12 .9a11.2 11.2 0 0 0-3.54 21.83c.56.1.77-.24.77-.54v-2.1c-3.13.7-3.79-1.33-3.79-1.33-.51-1.3-1.25-1.64-1.25-1.64-1.02-.7.08-.69.08-.69 1.13.08 1.72 1.15 1.72 1.15 1 1.72 2.63 1.22 3.27.94.1-.73.4-1.22.72-1.5-2.5-.29-5.13-1.25-5.13-5.57 0-1.23.44-2.24 1.15-3.03-.1-.28-.5-1.43.12-2.98 0 0 .94-.3 3.08 1.15a10.7 10.7 0 0 1 5.6 0c2.14-1.45 3.08-1.15 3.08-1.15.62 1.55.23 2.7.12 2.98.72.79 1.15 1.8 1.15 3.03 0 4.33-2.63 5.28-5.14 5.56.4.35.76 1.03.76 2.08v3.1c0 .3.2.65.77.54A11.2 11.2 0 0 0 12 .9Z' },
  { name: 'YouTube', url: 'https://www.youtube.com/@aritti', path: 'M23.5 6.5a3 3 0 0 0-2.1-2.1C19.5 4 12 4 12 4s-7.5 0-9.4.4A3 3 0 0 0 .5 6.5 31 31 0 0 0 0 12a31 31 0 0 0 .5 5.5 3 3 0 0 0 2.1 2.1c1.9.4 9.4.4 9.4.4s7.5 0 9.4-.4a3 3 0 0 0 2.1-2.1A31 31 0 0 0 24 12a31 31 0 0 0-.5-5.5ZM10 15.5v-7l6 3.5-6 3.5Z' },
]

const SocialIcon = ({ path }: { path: string }) => <svg aria-hidden="true" viewBox="0 0 24 24" width="17" height="17" fill="currentColor"><path fillRule="evenodd" d={path}/></svg>

function Artwork({ src, className }: { src: string; className: string }) {
  return <img src={src} alt="" className={className} onError={event => { event.currentTarget.hidden = true }}/>
}

function Tile({ entry, onOpen }: { entry: Entry; onOpen: (entry: Entry) => void }) {
  return <a data-nav href={entry.url} title={entry.name} target="_blank" rel="noopener noreferrer" onClick={() => onOpen(entry)} className="tile square-card group overflow-hidden rounded-xl border border-[#29362e] bg-[#141c17]">
    <div className="square-art tile-pattern flex items-center justify-center" style={{ '--tile-color': categories[entry.category].color } as CSSProperties}>
      <span className="flex size-11 items-center justify-center rounded-xl border border-white/20 bg-black/40 text-white"><Icon name={categories[entry.category].icon} size={24}/></span>
    </div>
    <div className="tile-label flex min-h-[62px] items-center justify-between gap-1 px-3.5 py-2">
      <div className="min-w-0"><h3 className="truncate text-[15px] font-semibold">{entry.name}</h3><p className="truncate text-sm text-muted">{entry.category}</p></div>
      <span className="shrink-0 text-muted group-hover:text-accent"><Icon name="link" size={15}/></span>
    </div>
  </a>
}

const stateNames = { jugable: 'Jugable', beta: 'Beta', alfa: 'Alfa' } as const
const tones = ['#233d2d', '#163857', '#392956', '#581d23', '#245052', '#4a3a1e']
const tone = (id: string) => tones[[...id].reduce((sum, c) => sum + c.charCodeAt(0), 0) % tones.length]
// Steam's store texts come with HTML entities
const plain = (html: string) => new DOMParser().parseFromString(html, 'text/html').body.textContent ?? ''

function StateBadge({ state }: { state: Project['state'] }) {
  return <span className={`rounded-full px-2 py-1 text-xs font-bold ${state === 'jugable' ? 'bg-accent text-[#102217]' : 'border border-[#56665c] bg-[#15211c] text-ink'}`}>{stateNames[state] ?? state}</span>
}

function Cover({ project }: { project: Project }) {
  return <div className="square-art tile-pattern flex items-center justify-center" style={{ '--tile-color': tone(project.id) } as CSSProperties}>
    <span aria-hidden="true" className="cover-letters">{project.name.split(/[\s:]+/).filter(Boolean).slice(0, 2).map(word => word[0]).join('')}</span>
    {project.art && <Artwork key={project.art} src={project.art} className="absolute inset-0 h-full w-full object-cover"/>}
  </div>
}

const outdated = (project: Project, ios: boolean) => ios && !project.local.compatible
// a Steam game the signed-in account does not have (only once Steam has answered, and never one already on the phone)
const unowned = (project: Project, steam: SteamAccount) =>
  project.kind === 'steam' && steam.loggedIn && project.owned === false && !project.local.installed && !project.local.job?.active

function status(project: Project) {
  const { local } = project
  if (local.job?.active) return `${local.job.percent}%`
  if (local.update) return 'Actualizar'
  if (local.installed) return 'Instalado'
  return ''
}

// what the game's files take on the phone
const onPhone = (bytes: number) => bytes >= 1e9 ? `${(bytes / 1e9).toLocaleString('es', { maximumFractionDigits: 1 })} GB` : `${Math.round(bytes / 1e6)} MB`

function ProjectCard({ project, locked, missing, onOpen }: { project: Project; locked: boolean; missing: boolean; onOpen: () => void }) {
  return <button data-nav type="button" onClick={onOpen} className="tile project-card overflow-hidden rounded-xl border border-[#29362e] bg-[#141c17] text-left">
    <div className={`project-art ${locked || missing ? 'locked' : ''}`}>
      <Cover project={project}/>
      {locked ? <span className="update-note"><Icon name="download" size={22}/>Actualizá el launcher</span>
        : missing && <span className="update-note"><span className="rounded-full bg-accent px-4 py-1.5 text-[#102217]">Adquirir</span></span>}
      <span className="absolute left-2.5 top-2.5"><StateBadge state={project.state}/></span>
      {status(project) && <span className="absolute right-2.5 top-2.5 rounded-full bg-black/70 px-2 py-1 text-xs font-bold text-accent">{status(project)}</span>}
    </div>
    <div className="px-3 py-2">
      <h3 className="truncate text-sm font-bold">{project.name}</h3>
      <p className="mt-1 flex items-center justify-between gap-2">
        <span className="source-label">{project.label}</span>
        {(project.local.size ?? 0) >= 1e6 && <span className="shrink-0 text-xs text-muted">{onPhone(project.local.size!)}</span>}
      </p>
    </div>
  </button>
}

function News({ projects, quiet, suspended, onOpen }: { projects: Project[]; quiet: boolean; suspended: boolean; onOpen: (id: string) => void }) {
  const [slide, setSlide] = useState(0)
  const [running, setRunning] = useState(() => !window.matchMedia('(prefers-reduced-motion: reduce)').matches)
  const count = projects.length
  const current = count ? slide % count : 0
  const shift = (step: number) => setSlide(value => (value % count + step + count) % count)
  useEffect(() => {
    if (!running || quiet || suspended || count < 2) return
    const timer = window.setTimeout(() => setSlide(value => (value + 1) % count), 7000)
    return () => window.clearTimeout(timer)
  }, [running, quiet, suspended, slide, count])
  const control = 'news-control flex size-11 shrink-0 items-center justify-center rounded-lg text-accent hover:bg-[#24382b]'

  return <section aria-labelledby="news-title" className={`min-w-0 ${quiet ? 'quiet-news' : ''}`}>
    <div className="section-heading view-enter mb-4">
      <p className="mb-1 text-xs font-bold tracking-[.18em] text-accent">DESDE EL PROYECTO</p>
      <h2 id="news-title" className="panel-title text-[30px] font-semibold leading-tight tracking-[-.045em]">Novedades</h2>
    </div>
    <div style={{ '--i': 1 } as CSSProperties} className="news-banner view-enter grid overflow-hidden rounded-[14px] border border-[#344a3b] bg-[#101913]">
      {projects.map((project, index) => <button type="button" key={project.id} data-nav={index === current ? '' : undefined} tabIndex={index === current ? 0 : -1} aria-hidden={index !== current} onClick={() => onOpen(project.id)} className="news-slide relative isolate flex flex-col items-start justify-end text-left" style={{ backgroundColor: tone(project.id) }}>
        {project.art ? <Artwork key={project.art} src={project.art} className="news-image absolute inset-0 -z-20 h-full w-full object-cover"/> : <span aria-hidden="true" className="tile-pattern news-image absolute inset-0 -z-20" style={{ '--tile-color': tone(project.id) } as CSSProperties}/>}
        <span className="news-shade absolute inset-0 -z-10"/>
        <span className="news-copy block">
          <span className="news-tag mb-2 block w-fit rounded-full border border-[#527460] bg-[#172e24] px-2.5 py-1 text-xs font-bold tracking-[.11em] text-[#bfe1c4]">{project.version ? `VERSIÓN ${project.version.replace(/^v/, '')}` : project.label.toUpperCase()}</span>
          <span className="news-name block text-[clamp(31px,4.4vw,64px)] font-semibold leading-none tracking-[-.06em]">{project.name}</span>
          <span className="news-summary mt-2 block max-w-[350px] text-sm leading-relaxed text-[#e2ece4]">{project.description}</span>
        </span>
      </button>)}
    </div>
    {count > 1 && <div className="mt-2 flex items-center justify-between gap-1">
      <div className="flex items-center gap-1.5 pl-1 text-sm font-semibold text-muted" aria-label={`Novedad ${current + 1} de ${count}`}><span key={`${current}-${running}-${suspended}`} className={`countdown mr-1 ${running && !quiet && !suspended ? 'running' : ''}`}><span/></span>{String(current + 1).padStart(2, '0')} / {String(count).padStart(2, '0')}</div>
      <div className="flex items-center">
        <button data-nav data-sound="next" className={control} onClick={() => shift(-1)} aria-label="Novedad anterior"><span className="rotate-180"><Icon name="chevron" size={17}/></span></button>
        <button data-nav className={control} onClick={() => setRunning(value => !value)} disabled={quiet} aria-label={running ? 'Pausar novedades' : 'Reproducir novedades'}><Icon name={running ? 'pause' : 'play'} size={17}/></button>
        <button data-nav data-sound="next" className={control} onClick={() => shift(1)} aria-label="Siguiente novedad"><Icon name="chevron" size={17}/></button>
      </div>
    </div>}
  </section>
}

const primary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg bg-accent px-5 text-sm font-bold text-[#102217] disabled:opacity-50'
const secondary = 'flex min-h-11 items-center justify-center gap-2 rounded-lg border border-[#496253] px-4 text-sm font-semibold hover:bg-[#26382c] disabled:opacity-50'

type SignIn = (qr: boolean) => void

function SteamSignIn({ steam, onSignIn }: { steam: SteamAccount; onSignIn: SignIn }) {
  return <div className="flex flex-wrap gap-2">
    <button data-nav type="button" className={primary} onClick={() => onSignIn(false)}>Iniciar sesión</button>
    <button data-nav type="button" className={secondary} disabled={steam.busy} onClick={() => onSignIn(true)}>Con código QR</button>
  </div>
}

// the install's progress: the bar, what it is doing, and how much, how fast and how long
function JobProgress({ project }: { project: Project }) {
  const job = project.local.job!
  const [, tick] = useState(0)
  useEffect(() => {
    const id = window.setInterval(() => tick(n => n + 1), 1000)
    return () => window.clearInterval(id)
  }, [])
  const downloading = job.status.startsWith('Descargando')
  return <div className="grid gap-1.5">
    {job.active && <div role="progressbar" aria-valuenow={job.percent} aria-valuemin={0} aria-valuemax={100} className="progress-track"><span className="progress-fill" style={{ transform: `scaleX(${Math.max(job.percent, 3) / 100})` }}/></div>}
    {job.active && project.kind === 'steam' && !project.local.installed && <p className="text-xs font-bold uppercase tracking-[.14em] text-accent">{downloading ? 'Paso 1 de 2 · Descarga' : 'Paso 2 de 2 · Conversión'}</p>}
    <p role="status" className={`flex items-center gap-2 text-sm ${job.failed ? 'shake text-[#ffc1b8]' : 'text-muted'}`}>{job.active && <span className="bob text-accent"><Icon name="download" size={15}/></span>}{job.active ? `${job.percent}% · ${plainStatus(job.status)}` : job.status}</p>
    {job.active && <dl className="job-details">{details(project.id).map(d => <div key={d.label}><dt>{d.label}</dt><dd>{d.value}</dd></div>)}</dl>}
  </div>
}

function Detail({ project, steam, info, ios, onSignIn, onPlay }: { project: Project; steam: SteamAccount; info?: SteamInfo; ios: boolean; onSignIn: SignIn; onPlay: () => void }) {
  const [confirm, setConfirm] = useState(false)
  const { local } = project
  const job = local.job
  const fromSteam = project.kind === 'steam'
  const description = info ? plain(info.description) : project.description

  let actions: ReactNode
  // iOS: the games are inside the app; what is installed per game is its files
  if (outdated(project, ios)) actions = <div className="grid gap-2 text-sm">
    <p className="font-bold">Para jugarlo, actualizá Refugio</p>
    <p className="text-muted">En iPhone los juegos vienen dentro de la app, así que uno nuevo llega con un Refugio.ipa nuevo.</p>
    <ol className="steam-steps">
      <li>Bajá el Refugio.ipa más nuevo (avisamos en el Discord).</li>
      <li>Instalalo con iloader encima del que tenés. No borres la app.</li>
      <li>Tus juegos y tu cuenta quedan como estaban.</li>
    </ol>
    <button data-nav data-initial type="button" className={`${primary} w-fit`} onClick={() => native.open(community[0].url)}><Icon name="link" size={15}/>Abrir el Discord</button>
  </div>
  else if (ios && local.installed) actions = <div className="flex flex-wrap gap-2">
    {(local.modes ?? []).map((mode, i) => <button key={mode.id} data-nav data-initial={i === 0 ? '' : undefined} data-sound="launch" type="button" className={i === 0 ? primary : secondary} onClick={() => native.play(`${project.id}:${mode.id}`)}><Icon name="play" size={16}/>{mode.name}</button>)}
    <button data-nav type="button" className={secondary} onClick={() => { if (confirm) { native.uninstall(project.id); setConfirm(false) } else setConfirm(true) }}>{confirm ? '¿Borrar los archivos? Tocá de nuevo' : 'Desinstalar'}</button>
  </div>
  else if (ios && !fromSteam) actions = <div className="grid gap-2">
    <button data-nav data-initial data-sound="launch" type="button" className={`${primary} w-fit`} onClick={() => native.install(project.id)}><Icon name="download" size={16}/>Instalar</button>
    <p className="text-sm text-muted">Usa los archivos de tu copia del juego: te los pide al instalar.</p>
  </div>
  else if (unowned(project, steam)) actions = <div className="grid gap-2">
    <p className="text-sm font-bold">No adquirido</p>
    <p className="text-sm text-muted">Tu cuenta de Steam{steam.name ? ` (${steam.name})` : ''} no tiene {project.name}. Cuando lo tengas, lo instalás desde acá.</p>
    <button data-nav data-initial type="button" className={`${primary} w-fit`} onClick={() => native.open(`https://store.steampowered.com/app/${project.steamAppId}/`)}><Icon name="link" size={15}/>Ver en Steam</button>
  </div>
  else if (job?.active) actions = null
  else if (fromSteam && local.compatible === false) actions = <p className="text-sm text-[#ffc1b8]">{local.reason ?? 'Este teléfono no puede ejecutar apps de 32 bits, que es lo que necesita este juego.'}</p>
  else if (local.installed) actions = <div className="flex flex-wrap gap-2">
    <button data-nav data-initial data-sound="none" type="button" className={primary} onClick={onPlay}><Icon name="play" size={16}/>{fromSteam ? 'Jugar' : 'Abrir'}</button>
    {!fromSteam && local.update && <button data-nav data-sound="download" type="button" className={secondary} onClick={() => native.install(project.id)}><Icon name="download" size={16}/>Actualizar a {project.version}</button>}
    <button data-nav type="button" className={secondary} onClick={() => { if (confirm || !fromSteam) { native.uninstall(project.id); setConfirm(false) } else setConfirm(true) }}>{confirm ? '¿Borrar el juego? Tocá de nuevo' : 'Desinstalar'}</button>
  </div>
  else if (!fromSteam) actions = <button data-nav data-initial data-sound="download" type="button" className={primary} onClick={() => native.install(project.id)}><Icon name="download" size={16}/>Instalar · {size(project.apkSize)}</button>
  else if (!steam.loggedIn) actions = <div className="grid gap-2">
    <p className="text-sm text-muted">Se descarga de Steam con tu propia cuenta (tiene que tener el juego). {steam.busy ? steam.status : ''}</p>
    <SteamSignIn steam={steam} onSignIn={onSignIn}/>
  </div>
  else actions = <div className="grid gap-2">
    <p className="text-sm text-muted">{project.owned ? `Sesión de ${steam.name || 'Steam'}: ${project.downloadNote ?? 'son unos 350 MB de descarga y 500 MB instalado.'}` : steam.status}</p>
    <button data-nav data-initial data-sound="download" type="button" className={`${primary} w-fit`} disabled={!project.owned} onClick={() => native.install(project.id)}><Icon name="download" size={16}/>Instalar</button>
  </div>

  return <div className="grid gap-3">
    <div className="detail-top">
      <div className="detail-art overflow-hidden rounded-lg"><Cover project={{ ...project, art: info?.header || project.art }}/></div>
      <div className="grid content-start gap-2">
        <p className="flex flex-wrap items-center gap-2"><StateBadge state={project.state}/><span className="source-label">{project.label}</span></p>
        {actions}
        {job && (job.active || job.failed) && <JobProgress project={project}/>}
      </div>
    </div>
    <p className="text-sm leading-relaxed">{description}</p>
    {info && <>
      <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
        {info.developers?.length ? <><dt className="text-muted">Desarrollador</dt><dd>{info.developers.join(', ')}</dd></> : null}
        {info.released ? <><dt className="text-muted">Lanzamiento</dt><dd>{info.released}</dd></> : null}
        {info.genres.length ? <><dt className="text-muted">Géneros</dt><dd>{info.genres.join(', ')}</dd></> : null}
        {info.metacritic ? <><dt className="text-muted">Metacritic</dt><dd>{info.metacritic}</dd></> : null}
      </dl>
      <div className="shots shrink-0">{info.screenshots.map(shot => <img key={shot} src={shot} alt="" loading="lazy"/>)}</div>
    </>}
    {!fromSteam && <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
      <dt className="text-muted">Última versión</dt><dd>{project.version}{project.published ? ` · ${new Date(project.published).toLocaleDateString('es')}` : ''}</dd>
      {local.version ? <><dt className="text-muted">Instalada</dt><dd>{local.version}</dd></> : null}
    </dl>}
    <div className="flex flex-wrap gap-2">
      {project.url && <button data-nav type="button" className={secondary} onClick={() => native.open(project.url!)}><Icon name="link" size={15}/>Ver en GitHub</button>}
      {project.steamAppId && !unowned(project, steam) && <button data-nav type="button" className={secondary} onClick={() => native.open(`https://store.steampowered.com/app/${project.steamAppId}/`)}><Icon name="link" size={15}/>Ver en Steam</button>}
    </div>
  </div>
}

function Toggle({ label, on, onChange }: { label: string; on: boolean; onChange: () => void }) {
  return <button data-nav data-sound="none" type="button" role="switch" aria-checked={on} onClick={onChange} className="flex min-h-11 w-full items-center justify-between gap-4 rounded-lg bg-[#202e25] p-3 text-left text-sm font-semibold">{label}<span aria-hidden="true" className="switch"/></button>
}

function Settings({ account, steam, quiet, ios, swapAB, onQuiet, onSignIn, onAccount }: { account: RefugioAccount; steam: SteamAccount; quiet: boolean; ios: boolean; swapAB: boolean; onQuiet: () => void; onSignIn: SignIn; onAccount: (mode: AccountMode) => void }) {
  const [sounds, setOn] = useState(soundsOn)
  return <div className="stagger">
    <section aria-labelledby="accounts-title">
      <h3 id="accounts-title" className="text-base font-bold">Cuentas</h3>
      <div className="mt-2 grid gap-2 rounded-lg bg-[#202e25] p-3 text-sm">
        <div className="flex items-center gap-2">
          <span className="shrink-0 text-accent"><Icon name="account" size={18}/></span>
          <div className="min-w-0 flex-1"><p className="font-semibold">Cuenta de Steam</p><p className="text-muted">{steam.status}</p></div>
          {steam.loggedIn && <span className="badge-live size-2 rounded-full bg-accent" aria-label="Conectado"/>}
        </div>
        {steam.loggedIn
          ? <>
            {steam.playing.length > 0 && <p><span className="text-muted">Jugando Stick Fight: </span>{steam.playing.join(', ')}</p>}
            <p><span className="text-muted">Amigos conectados ({steam.online.length}){steam.online.length ? ': ' : ''}</span>{steam.online.join(', ')}</p>
            <button data-nav type="button" className={`${secondary} w-fit`} onClick={native.steamLogout}>Cerrar sesión</button>
          </>
          : <SteamSignIn steam={steam} onSignIn={onSignIn}/>}
      </div>
    </section>
    <div className="mt-3 grid gap-2">
      {ios && <Toggle label="Invertir A/B y X/Y del mando" on={swapAB} onChange={() => native.swapAB(!swapAB)}/>}
      <Toggle label="Sonidos" on={sounds} onChange={() => { setSounds(!sounds); setOn(!sounds); play('on') }}/>
      <Toggle label="Atenuar fondo" on={quiet} onChange={() => { play(quiet ? 'off' : 'on'); onQuiet() }}/>
    </div>
    <div className="mt-3 flex flex-wrap items-center gap-2" role="group" aria-label="Redes sociales">
      {community.map(item => <button key={item.name} data-nav type="button" className="flex min-h-10 flex-1 items-center justify-center gap-2 rounded-lg text-sm text-muted hover:bg-[#26382c] hover:text-ink" onClick={() => native.open(item.url)}><SocialIcon path={item.path}/>{item.name}</button>)}
    </div>
  </div>
}

function stored<T>(key: string, fallback: T): T {
  try { return JSON.parse(localStorage.getItem(key) ?? '') as T } catch { return fallback }
}

type Modal = { type: 'search' | 'add' | 'settings' } | { type: 'project'; id: string } | { type: 'steam'; back: Modal } | { type: 'account'; mode: AccountMode; back: Modal }

export default function App() {
  const { platform, swapAB, account, projects, steam, info, loading, error: catalogError } = useRefugio()
  const ios = platform === 'ios'
  const [view, setView] = useState<'home' | 'library'>('home')
  const [entries, setEntries] = useState<Entry[]>(() => stored('links', []))
  const [modal, setModal] = useState<Modal | null>(null)
  const [query, setQuery] = useState('')
  const [error, setError] = useState('')
  const [quiet, setQuiet] = useState(() => stored('quiet', false))
  const [time, setTime] = useState(() => new Date())
  const dialog = useRef<HTMLDialogElement>(null)
  const trigger = useRef<HTMLElement | null>(null)
  const shown = modal?.type === 'project' ? projects.find(p => p.id === modal.id) : undefined
  const [launching, setLaunching] = useState<Project | null>(null)
  const [fresh, setFresh] = useState(true)
  const wasOpen = useRef(false)
  const before = useRef<{ loggedIn: boolean; error: string; jobs: Record<string, string> } | null>(null)
  useTouchFeedback()

  useEffect(() => {
    const id = window.setTimeout(() => setFresh(false), 3000)
    return () => window.clearTimeout(id)
  }, [])
  useEffect(() => {
    if (!!modal !== wasOpen.current) play(modal ? 'open' : 'close')
    wasOpen.current = !!modal
  }, [modal])
  // measured even with the game's page closed, so it knows the speed when it opens
  useEffect(() => { projects.forEach(p => observe(p.id, p.local.job)) }, [projects])
  // what happened on the phone's side is heard too: signed in, downloaded, failed
  useEffect(() => {
    const jobs = Object.fromEntries(projects.map(p => [p.id, p.local.job?.active ? 'active' : p.local.job?.failed ? 'failed' : p.local.installed ? 'installed' : '']))
    const last = before.current
    if (last) {
      if (steam.loggedIn && !last.loggedIn && modal) play('success')
      if (steam.error && steam.error !== last.error) play('error')
      for (const [id, now] of Object.entries(jobs)) {
        if (last.jobs[id] === 'active' && now === 'installed') play('done')
        if (last.jobs[id] === 'active' && now === 'failed') play('error')
      }
    }
    before.current = { loggedIn: steam.loggedIn, error: steam.error, jobs }
  }, [projects, steam])

  useEffect(() => {
    const id = window.setInterval(() => setTime(new Date()), 15000)
    return () => window.clearInterval(id)
  }, [])
  useEffect(() => { localStorage.setItem('links', JSON.stringify(entries)) }, [entries])
  useEffect(() => { localStorage.setItem('quiet', JSON.stringify(quiet)) }, [quiet])

  useEffect(() => {
    if (modal && dialog.current && !dialog.current.open) {
      dialog.current.showModal()
      dialog.current.querySelector<HTMLElement>('[data-initial]')?.focus()
    } else if (!modal && dialog.current?.open) {
      dialog.current.close()
      const returnTo = trigger.current?.isConnected ? trigger.current : document.querySelector<HTMLElement>('nav [aria-current="page"]')
      returnTo?.focus()
    }
  }, [modal])

  // closing: the dialog leaves first; the Steam screen goes back to where it was opened from
  const dismiss = () => {
    if (modal?.type === 'account') { setModal(modal.back); return }
    if (modal?.type === 'steam') {
      if (!steam.loggedIn) native.steamCancel()
      setModal(modal.back)
      return
    }
    dialog.current?.classList.add('closing')
    window.setTimeout(() => { dialog.current?.classList.remove('closing'); setModal(null) }, 160)
  }
  const signIn: SignIn = qr => {
    if (!modal) return
    if (qr) native.steamQr()
    setModal({ type: 'steam', back: modal })
  }
  const start = (project: Project) => {
    // after an app update the game is brought up to date first: its progress shows on its page
    if (project.kind === 'steam' && project.local.update) { native.play(project.id); openProject(project.id); return }
    play('launch')
    setModal(null)
    setLaunching(project)
    window.setTimeout(() => native.play(project.id), 850)
    window.setTimeout(() => setLaunching(null), 3000)
  }

  // a sideways swipe: left from Inicio to Biblioteca, right to come back
  useEffect(() => {
    let from: { x: number; y: number } | null = null
    const down = (event: TouchEvent) => {
      from = null
      if (modal || event.touches.length !== 1) return
      // not on something that scrolls sideways by itself
      for (let el = event.target as Element | null; el && el !== document.documentElement; el = el.parentElement)
        if (el.scrollWidth > el.clientWidth + 4 && /auto|scroll/.test(getComputedStyle(el).overflowX)) return
      from = { x: event.touches[0].clientX, y: event.touches[0].clientY }
    }
    const up = (event: TouchEvent) => {
      if (!from) return
      const dx = event.changedTouches[0].clientX - from.x
      const dy = event.changedTouches[0].clientY - from.y
      from = null
      if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 1.8) return
      const next = dx < 0 ? 'library' : 'home'
      if (next !== view) { play('tab'); setView(next) }
    }
    window.addEventListener('touchstart', down, { passive: true })
    window.addEventListener('touchend', up, { passive: true })
    return () => { window.removeEventListener('touchstart', down); window.removeEventListener('touchend', up) }
  }, [modal, view])

  // the phone's back gesture / the gamepad's B: closes what is open
  useEffect(() => {
    window.refugioBack = () => {
      if (modal) { dismiss(); return true }
      if (view !== 'home') { setView('home'); return true }
      return false
    }
  }, [modal, view, steam.loggedIn])

  const open = (next: Modal) => {
    trigger.current = document.activeElement instanceof HTMLElement ? document.activeElement : null
    setQuery('')
    setError('')
    setModal(next)
  }
  const openProject = (id: string) => open({ type: 'project', id })

  // arrows (keyboard) and the d-pad move to the nearest control that way; with nothing left there, the page scrolls
  const move = (x: number, y: number) => {
    const scope: ParentNode = modal && dialog.current ? dialog.current : document
    const items = [...scope.querySelectorAll<HTMLElement>('[data-nav]:not(:disabled)')].filter(item => item.getClientRects().length > 0)
    const from = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (!from || !items.includes(from)) { items[0]?.focus(); return }
    const origin = from.getBoundingClientRect()
    const ranked = items.filter(item => item !== from).map(item => {
      const rect = item.getBoundingClientRect()
      const dx = rect.x + rect.width / 2 - origin.x - origin.width / 2
      const dy = rect.y + rect.height / 2 - origin.y - origin.height / 2
      const ahead = dx * x + dy * y
      const across = Math.abs(dx * y - dy * x)
      return { item, ahead, score: ahead + across * 2.8 }
    }).filter(candidate => candidate.ahead > 8).sort((a, b) => a.score - b.score)
    if (ranked[0]) { play('move'); ranked[0].item.focus(); ranked[0].item.scrollIntoView({ block: 'nearest' }) }
    else if (y) (modal ? dialog.current : document.scrollingElement)?.scrollBy({ top: y * 140, behavior: 'smooth' })
  }
  const section = (next: 'home' | 'library') => { if (!modal && next !== view) { play('tab'); setView(next) } }

  useEffect(() => {
    function keys(event: KeyboardEvent) {
      if (event.altKey || event.ctrlKey || event.metaKey || (event.target instanceof HTMLElement && ['INPUT', 'TEXTAREA'].includes(event.target.tagName))) return
      if (event.key === '/' && !modal) { event.preventDefault(); open({ type: 'search' }); return }
      if ((event.key === 'Escape' || event.key === 'Backspace') && !modal) { event.preventDefault(); window.refugioBack?.(); return }
      if (event.key === 'Backspace') { event.preventDefault(); dismiss(); return }
      if (event.key === 'F3') { event.preventDefault(); if (modal) dismiss(); else open({ type: 'settings' }); return }
      if (event.key === 'PageUp' || event.key === 'q') { section('home'); return }
      if (event.key === 'PageDown' || event.key === 'e') { section('library'); return }
      const directions: Record<string, [number, number]> = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }
      const direction = directions[event.key]
      if (direction) { event.preventDefault(); move(...direction) }
    }
    window.addEventListener('keydown', keys)
    const touched = () => document.documentElement.classList.remove('by-pad')
    window.addEventListener('pointerdown', touched)
    // a gamepad, from the phone side: Android sends what its keys do not cover, iOS everything
    window.refugioPad = action => {
      document.documentElement.classList.add('by-pad')     // shows what is selected: the browser only does it for real keys
      if (action === 'up') move(0, -1)
      else if (action === 'down') move(0, 1)
      else if (action === 'left') move(-1, 0)
      else if (action === 'right') move(1, 0)
      else if (action === 'ok') {
        const on = document.activeElement
        if (on instanceof HTMLElement && on !== document.body) on.click()
        else move(0, 1)
      }
      else if (action === 'back') window.refugioBack?.()
      else if (action === 'prev') section('home')
      else if (action === 'next') section('library')
      else if (action === 'search') { if (!modal) open({ type: 'search' }) }
      else if (action === 'menu') { if (modal) dismiss(); else open({ type: 'settings' }) }
    }
    return () => { window.removeEventListener('keydown', keys); window.removeEventListener('pointerdown', touched) }
  }, [modal, view, steam.loggedIn])

  function add(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const name = String(form.get('name') ?? '').trim()
    const raw = String(form.get('url') ?? '').trim()
    const category = String(form.get('category')) as Category
    try {
      if (!name || !raw || !Object.prototype.hasOwnProperty.call(categories, category)) throw new Error()
      const url = new URL(/^[a-z][a-z\d+.-]*:/i.test(raw) ? raw : `https://${raw}`)
      if (!['https:', 'http:'].includes(url.protocol) || !url.hostname.includes('.') || url.username || url.password) throw new Error()
      setEntries(list => [...list, { id: `custom-${Date.now()}`, name, category, url: url.href }])
      setModal(null)
    } catch { setError('Escribe un nombre y una dirección web válida, como ejemplo.com.') }
  }

  const matches = (text: string) => text.toLocaleLowerCase('es').includes(query.trim().toLocaleLowerCase('es'))
  const news = [...projects].sort((a, b) => (b.published ?? '9').localeCompare(a.published ?? '9'))
  const installed = projects.filter(p => p.local.installed)
  const navClass = (active: boolean) => `nav-link flex min-h-11 items-center gap-2 rounded-lg px-3.5 text-sm font-semibold ${active ? 'bg-[#223227] text-accent' : 'text-muted hover:bg-white/5 hover:text-ink'}`
  const date = new Intl.DateTimeFormat('es', { weekday: 'long', day: 'numeric', month: 'long' }).format(time)
  const addTile = <button data-nav type="button" onClick={() => open({ type: 'add' })} aria-label="Añadir un acceso rápido" className="tile square-card group overflow-hidden rounded-xl border border-dashed border-[#52715b] bg-[#141f18] text-left">
    <span className="square-art tile-pattern flex items-center justify-center" style={{ '--tile-color': '#20392b' } as CSSProperties}><span className="flex size-11 items-center justify-center rounded-xl border border-[#50715b] bg-[#243d2e] text-accent"><Icon name="plus" size={22}/></span></span>
    <span className="tile-label flex min-h-[62px] items-center px-3.5 py-2 text-sm font-bold text-accent">Añadir</span>
  </button>

  return <div className={`launcher-frame relative isolate flex min-h-svh flex-col ${quiet ? 'quiet-frame' : ''} ${fresh ? 'first-load' : ''} ${projects.some(p => p.local.job?.active) ? 'working' : ''}`}>
    <Splash/>
    {launching && <Launching project={launching}/>}
    <Particles/>
    <div aria-hidden="true" className="ambient-lines pointer-events-none fixed inset-0 -z-10 overflow-hidden"/>
    <header className="launcher-header border-b border-[#222e26] bg-[#0c120e]">
      <div className="shell header-inner grid min-h-[72px] grid-cols-[1fr_auto_1fr] items-center gap-4">
        <button data-nav data-sound="tab" type="button" onClick={() => setView('home')} className="flex min-h-11 w-fit items-center gap-3 rounded-md text-left" aria-label="Refugio, inicio">
          <span className="logo-badge flex size-9 items-center justify-center rounded-[10px] border border-[#334c3b] bg-[#203428] text-accent"><Icon name="refugio" size={27}/></span>
          <span className="wordmark text-[17px] font-bold tracking-[.19em]">REFUGIO</span>
        </button>
        <nav aria-label="Navegación principal" className="flex items-center gap-2">
          <button data-nav data-sound="tab" onClick={() => setView('home')} aria-current={view === 'home' ? 'page' : undefined} className={navClass(view === 'home')}><Icon name="home" size={17}/>Inicio</button>
          <button data-nav data-sound="tab" onClick={() => setView('library')} aria-current={view === 'library' ? 'page' : undefined} className={navClass(view === 'library')}><Icon name="grid" size={16}/>Biblioteca</button>
        </nav>
        <div className="header-tools flex items-center justify-end gap-2">
          <div className="community flex items-center gap-1.5" role="group" aria-label="Redes sociales">
            {community.map(item => <button key={item.name} data-nav type="button" className="icon-btn social-btn" onClick={() => native.open(item.url)} aria-label={item.name}><SocialIcon path={item.path}/></button>)}
          </div>
          <button data-nav type="button" aria-label="Cuenta y ajustes" onClick={() => open({ type: 'settings' })} className="icon-btn gear relative"><Icon name="settings" size={21}/>{steam.loggedIn && <span className="absolute right-1.5 top-1.5 size-2 rounded-full bg-accent"/>}</button>
          <div className="clock ml-2 border-l border-[#304035] pl-4 text-[15px] font-semibold tabular-nums">{new Intl.DateTimeFormat('es', { hour: '2-digit', minute: '2-digit', hour12: false }).format(time)}</div>
        </div>
      </div>
    </header>

    <main className={`shell launcher-main flex-1 pb-8 pt-7 ${view === 'home' ? 'home-layout' : ''}`}>
      <h1 className="sr-only">Refugio · {view === 'home' ? 'Inicio' : 'Biblioteca'}</h1>
      {view === 'home' && <News projects={news} quiet={quiet} suspended={modal !== null} onOpen={openProject}/>}
      {view === 'home' && <section className="quick-section min-w-0" aria-labelledby="grid-title">
        <div className="section-heading view-enter mb-4" style={{ '--i': 2 } as CSSProperties}>
          <p className="mb-1 text-xs font-bold tracking-[.18em] text-accent">TU COLECCIÓN</p>
          <h2 id="grid-title" className="panel-title text-[30px] font-semibold leading-tight tracking-[-.045em]">Accesos rápidos</h2>
        </div>
        <div className="tiles stagger grid gap-3.5">
          {installed.map(p => <button key={p.id} data-nav type="button" title={p.name} data-sound={p.local.job?.active ? 'tap' : 'none'} onClick={() => p.local.job?.active ? openProject(p.id) : start(p)} className="tile square-card overflow-hidden rounded-xl border border-[#395643] bg-[#141c17]">
            <Cover project={p}/><span className="tile-label flex items-center justify-center"><h3 className="truncate text-[15px] font-semibold">{p.name}</h3></span>
          </button>)}
          {entries.slice().reverse().map(entry => <Tile key={entry.id} entry={entry} onOpen={() => {}}/>)}
          {addTile}
        </div>
        {!installed.length && <p className="mt-3 text-sm leading-relaxed text-muted">Lo que instales desde la Biblioteca aparece acá.</p>}
      </section>}
      {view === 'library' && <section className="min-w-0" aria-labelledby="grid-title">
        <div className="section-heading view-enter mb-4 flex items-end justify-between gap-3">
          <div>
            <p className="mb-1 text-xs font-bold tracking-[.18em] text-accent">PROYECTOS</p>
            <h2 id="grid-title" className="panel-title text-[30px] font-semibold leading-tight tracking-[-.045em]">Biblioteca</h2>
          </div>
          <button data-nav data-sound="refresh" type="button" className={secondary} disabled={loading} onClick={native.refresh}><span className={loading ? 'animate-spin' : ''}><Icon name="refresh" size={16}/></span>{loading ? 'Buscando…' : 'Buscar nuevos'}</button>
        </div>
        {catalogError && <p role="status" className="mb-3 text-sm text-[#ffd9a0]">{catalogError}</p>}
        <div className="catalog-grid stagger grid gap-3">
          {projects.map(p => <ProjectCard key={p.id} project={p} locked={outdated(p, ios)} missing={unowned(p, steam)} onOpen={() => openProject(p.id)}/>)}
        </div>
      </section>}
    </main>

    <footer className="launcher-footer border-t border-[#26342a] bg-[#0c120e]">
      <div className="shell flex min-h-[61px] flex-wrap items-center justify-between gap-x-6 gap-y-2 py-2 text-sm text-muted">
        <div className="flex items-center gap-2.5"><span className="size-1.5 rounded-full bg-accent"/><span className="first-letter:uppercase">{date}</span></div>
        <button type="button" onClick={() => open({ type: 'search' })} className="flex min-h-11 items-center gap-2 rounded-md hover:text-accent"><kbd>/</kbd> Buscar</button>
      </div>
    </footer>

    <dialog ref={dialog} onCancel={event => { event.preventDefault(); dismiss() }} aria-labelledby="dialog-title" className={`launcher-dialog fixed m-auto rounded-2xl border border-[#405849] bg-[#151f19] p-6 text-ink ${modal?.type === 'project' ? 'detail-dialog' : 'w-[min(92vw,460px)]'}`}>
      <div className="mb-4 flex items-center justify-between gap-3">
        <h2 id="dialog-title" className="text-2xl font-semibold tracking-tight">{modal?.type === 'account' ? 'Cuenta Refugio' : modal?.type === 'steam' ? 'Iniciar sesión en Steam' : modal?.type === 'search' ? 'Buscar' : modal?.type === 'add' ? 'Añadir acceso' : modal?.type === 'project' ? shown?.name : 'Ajustes'}</h2>
        <button data-nav data-sound="none" type="button" aria-label="Cerrar" onClick={dismiss} className="icon-btn"><Icon name="close"/></button>
      </div>
      {modal?.type === 'project' && shown && <Detail key={shown.id} project={shown} steam={steam} info={shown.steamAppId ? info[String(shown.steamAppId)] : undefined} ios={ios} onSignIn={signIn} onPlay={() => start(shown)}/>}
      {modal?.type === 'steam' && <SteamPanel steam={steam} onDone={() => setModal(modal.back)}/>}
      {modal?.type === 'search' && <>
        <input data-initial className="field" aria-label="Filtrar por nombre" value={query} onChange={event => setQuery(event.target.value)} placeholder="Nombre"/>
        <ul className="mt-3 max-h-[34vh] overflow-auto">
          {projects.filter(p => matches(`${p.name} ${p.label}`)).map(p => <li key={p.id}><button data-nav type="button" className="flex min-h-11 w-full items-center justify-between rounded-lg px-2 text-left text-sm hover:bg-[#263a2e]" onClick={() => setModal({ type: 'project', id: p.id })}><span>{p.name} <span className="text-muted">· {p.label}</span></span><Icon name="chevron" size={16}/></button></li>)}
          {entries.filter(entry => matches(`${entry.name} ${entry.category}`)).map(entry => <li key={entry.id}><a data-nav className="flex min-h-11 items-center justify-between rounded-lg px-2 text-sm hover:bg-[#263a2e]" href={entry.url} onClick={() => setModal(null)}><span>{entry.name} <span className="text-muted">· {entry.category}</span></span><Icon name="link" size={16}/></a></li>)}
        </ul>
      </>}
      {modal?.type === 'add' && <form onSubmit={add} className="add-form grid gap-3">
        <label className="grid min-w-0 gap-1.5 text-sm font-semibold">Nombre<input data-initial className="field" name="name" required maxLength={48} placeholder="Nombre del acceso"/></label>
        <label className="grid min-w-0 gap-1.5 text-sm font-semibold">Categoría<select className="field" name="category" defaultValue="Juego">{Object.keys(categories).map(category => <option key={category}>{category}</option>)}</select></label>
        <label className="span-form grid min-w-0 gap-1.5 text-sm font-semibold">Enlace<input className="field" name="url" required inputMode="url" placeholder="https://…"/></label>
        {error && <p role="alert" className="span-form text-sm text-[#ffc1b8]">{error}</p>}
        <button type="submit" className="span-form mt-1 min-h-11 rounded-lg bg-accent px-4 text-sm font-bold text-[#102217]">Añadir</button>
      </form>}
      {modal?.type === 'account' && <AccountPanel account={account} start={modal.mode} onDone={() => setModal(modal.back)}/>}
      {modal?.type === 'settings' && <Settings account={account} steam={steam} quiet={quiet} ios={ios} swapAB={swapAB ?? true} onQuiet={() => setQuiet(!quiet)} onSignIn={signIn} onAccount={mode => setModal({ type: 'account', mode, back: modal })}/>}
    </dialog>
  </div>
}
