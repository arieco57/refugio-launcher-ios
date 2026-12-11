import { useEffect, useState, type CSSProperties } from 'react'
import { play, type Sound } from './sound'
import type { Project } from './native'

// the opening: the logo assembles over the launcher, then gets out of the way
export function Splash() {
  const [shown, setShown] = useState(true)
  useEffect(() => {
    play('hello')
    const timer = window.setTimeout(() => setShown(false), 1700)
    return () => window.clearTimeout(timer)
  }, [])
  if (!shown) return null
  return <div className="splash" aria-hidden="true" onClick={() => setShown(false)}>
    <span className="splash-ring"/><span className="splash-ring late"/>
    <span className="splash-mark"><svg viewBox="0 0 24 24" width="62" height="62" fill="currentColor"><path d="M13.6 5.6H8.1c-2.5 0-4.1 1.5-4.8 4L2 14.8c-.8 3.2 2.3 4.7 4.3 2.8l2.8-2.7h3.8l3.1 2.8c1.6 1.4 3.7.6 4.2-1.1l-3-1.8 1.4-2.2-3.9-1.6 1.2-2.2-3.2-1.2Z"/><path d="m17.3 5.5 2.6 1.2-1.5 1.8-1.9-.8Zm3.3 4.1 2 .6-.6 2.2-2.3-.8Zm1.1 4.3 1.3.8-.8 1.3-1.3-.8Z"/><path d="M7.8 8.7v4.4m-2.2-2.2H10" fill="none" stroke="#203428" strokeWidth="1.45"/></svg></span>
    <span className="splash-word">{[...'REFUGIO'].map((letter, i) => <span key={i} style={{ '--i': i } as CSSProperties}>{letter}</span>)}</span>
  </div>
}

// the game's cover fills the screen while it starts
export function Launching({ project }: { project: Project }) {
  return <div className="launching" role="status">
    {project.art && <img src={project.art} alt=""/>}
    <span className="launching-name">{project.name}</span>
    <span className="launching-bar"><span/></span>
  </div>
}

export function Particles() {
  return <div aria-hidden="true" className="particles pointer-events-none fixed inset-0 -z-10 overflow-hidden">
    {Array.from({ length: 14 }, (_, i) => <span key={i} style={{ '--x': `${(i * 37 + 7) % 100}%`, '--size': `${3 + (i * 5) % 6}px`, '--time': `${11 + (i * 7) % 13}s`, '--wait': `${-(i * 3) % 17}s` } as CSSProperties}/>)}
  </div>
}

// every touch leaves a ripple, and every control makes its sound (data-sound picks which, "none" for its own)
export function useTouchFeedback() {
  useEffect(() => {
    function down(event: PointerEvent) {
      const target = (event.target as Element).closest?.('button:not(:disabled), a[href]')
      if (!target) return
      const ripple = document.createElement('span')
      ripple.className = 'ripple'
      ripple.style.left = `${event.clientX}px`
      ripple.style.top = `${event.clientY}px`
      // an open dialog is above the whole page: the ripple goes inside it
      ;(target.closest('dialog') ?? document.body).appendChild(ripple)
      window.setTimeout(() => ripple.remove(), 600)
    }
    function click(event: MouseEvent) {
      const target = (event.target as Element).closest?.<HTMLElement>('button:not(:disabled), a[href]')
      if (!target) return
      const sound = target.dataset.sound ?? 'tap'
      if (sound !== 'none') play(sound as Sound)
    }
    document.addEventListener('pointerdown', down)
    document.addEventListener('click', click, true)
    return () => {
      document.removeEventListener('pointerdown', down)
      document.removeEventListener('click', click, true)
    }
  }, [])
}
