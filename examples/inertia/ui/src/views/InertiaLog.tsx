import type { JSX } from '@solidjs/web'
import { router } from '@nimgular/drift'
import { For, Show, createEffect, createSignal, onCleanup } from 'solid-js'

type EntryState = 'pending' | 'ok' | 'error' | 'prefetched'

type Entry = {
  id: number
  method: string
  path: string
  partial: string
  state: EntryState
  ms: number | null
}

type VisitDetail = {
  detail: {
    visit: {
      url: URL | string
      method?: string
      only?: unknown
      except?: unknown
      completed?: boolean
      prefetch?: boolean
    }
  }
}

const pathOf = (url: URL | string): string => {
  try {
    const parsed = typeof url === 'string' ? new URL(url, 'http://localhost') : url
    return `${parsed.pathname}${parsed.search}`
  } catch {
    return String(url)
  }
}

const listOf = (value: unknown): string =>
  Array.isArray(value) && value.length > 0 ? value.join(', ') : ''

const visitOf = (event: unknown): VisitDetail['detail']['visit'] =>
  (event as VisitDetail).detail.visit

/**
 * The Inertia visit log: what each button actually sent.
 *
 * Built on `router.on` so the example documents the event surface too. The
 * listeners are removed at component level (Solid 2 cannot attach an
 * `onCleanup` from inside an effect callback).
 */
export default function InertiaLog(props: { open?: boolean; limit?: number }): JSX.Element {
  const limit = () => props.limit ?? 8
  const [entries, setEntries] = createSignal<Entry[]>([])
  let seq = 0
  let offs: Array<() => void> = []

  onCleanup(() => {
    for (const off of offs) off()
    offs = []
  })

  createEffect(() => undefined, () => {
    const started = new Map<object, { id: number; at: number }>()

    const add = (entry: Entry) => setEntries((list) => [entry, ...list].slice(0, limit()))
    const patch = (id: number, next: Partial<Entry>) =>
      setEntries((list) => list.map((entry) => (entry.id === id ? { ...entry, ...next } : entry)))

    offs = [
      router.on('start', (event) => {
        const visit = visitOf(event)
        // A prefetch also fires 'start'; the 'prefetched' event owns that row.
        if (visit.prefetch === true) return
        const id = ++seq
        started.set(visit as object, { id, at: performance.now() })
        add({
          id,
          method: String(visit.method ?? 'get').toUpperCase(),
          path: pathOf(visit.url),
          partial: listOf(visit.only)
            ? `only=${listOf(visit.only)}`
            : listOf(visit.except)
              ? `except=${listOf(visit.except)}`
              : 'full visit',
          state: 'pending',
          ms: null,
        })
      }),
      router.on('finish', (event) => {
        const visit = visitOf(event)
        const track = started.get(visit as object)
        if (!track) return
        started.delete(visit as object)
        patch(track.id, {
          state: visit.completed ? 'ok' : 'error',
          ms: Math.round(performance.now() - track.at),
        })
      }),
      router.on('prefetched', (event) => {
        const visit = (event as { detail: { visit: { url: URL } } }).detail.visit
        add({
          id: ++seq,
          method: 'PREFETCH',
          path: pathOf(visit.url),
          partial: 'cache',
          state: 'prefetched',
          ms: null,
        })
      }),
    ]
  })

  return (
    <details class="eventlog" open={props.open}>
      <summary>
        Inertia events <span class="muted">· last {limit()}</span>
      </summary>
      <Show
        when={entries().length > 0}
        fallback={<p class="hint">No visits yet: press a button above.</p>}
      >
        <ol>
          <For each={entries()}>
            {(entry) => (
              <li class={`ev ${entry.state}`}>
                <code>
                  {entry.method} {entry.path}
                </code>
                <span class="ev-meta">
                  {entry.partial}
                  {entry.ms !== null ? ` · ${entry.ms} ms` : ''}
                  {` · ${entry.state}`}
                </span>
              </li>
            )}
          </For>
        </ol>
      </Show>
    </details>
  )
}

export { InertiaLog }
