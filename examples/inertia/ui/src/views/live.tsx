import { createInertiaApp, pulseLive } from '@nimgular/drift'
import type { InertiaComponent } from '@nimgular/drift'
import './app.css'

createInertiaApp({
  resolve: (name) => {
    const pages = import.meta.glob('../pages/**/*.tsx')
    const page = pages[`../pages/${name}.tsx`]
    if (!page) throw new Error(`drift: unknown page "${name}"`)
    return page() as Promise<{ default: InertiaComponent }>
  },
  live: pulseLive('/live'),
  progress: { color: '#7c9cff' },
  title: (title) => (title ? `${title} · Nimony live` : 'Nimony live'),
})