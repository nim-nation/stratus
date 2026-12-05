import { createInertiaApp } from '@nimgular/drift'
import Hello from '../pages/Hello'
import './app.css'

/**
 * The hello example's entry. It resolves one component and nothing else;
 * there is no Layout and no navigation, so it cannot link to routes the
 * server does not mount.
 */
createInertiaApp({
  resolve: (name) => {
    if (name === 'Hello') return Hello
    throw new Error(`drift: unknown page "${name}" in the hello example`)
  },
  progress: { color: '#7c9cff' },
  title: (title) => (title ? `${title} · Nimony` : 'Nimony · hello'),
})
