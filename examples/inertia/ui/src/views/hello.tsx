import { createInertiaApp } from '@nimgular/drift'
import Hello from '../pages/Hello'
import HelloError from './hello-error'
import './app.css'

/**
 * The hello example's entry. It resolves the one page this server mounts
 * and the Error component, with no Layout: the minimal server has no
 * navigation, so its error page must not link to routes it cannot serve.
 */
createInertiaApp({
  resolve: (name) => {
    if (name === 'Hello') return Hello
    if (name === 'Error') return HelloError
    throw new Error(`drift: unknown page "${name}" in the hello example`)
  },
  progress: { color: '#7c9cff' },
  title: (title) => (title ? `${title} · Nimony` : 'Nimony · hello'),
})
