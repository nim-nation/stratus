import type { JSX } from '@solidjs/web'
import { Deferred, Head, Link, router, usePage, usePrefetch, useProp, WhenVisible } from '@nimgular/drift'
import Layout from '../../views/Layout'
import InertiaLog from '../../views/InertiaLog'

type Stats = {
  users: number
  countries: number
  uptime: string
  computedTick: number
}

type PropsPage = {
  message: string
  servedTick: number
  lazy?: string
  stats?: Stats
}

export default function Props(): JSX.Element {
  const page = usePage<PropsPage>()
  const lazy = useProp<string>('lazy')
  const stats = useProp<Stats>('stats')
  const prefetch = usePrefetch('/feed')

  const updatedAt = () => {
    const value = prefetch.lastUpdatedAt()
    return value ? new Date(value).toLocaleTimeString() : '—'
  }

  return (
    <>
      <Head title="Labs · props" />
      <header class="page-head">
        <h1>Labs · server props</h1>
        <p class="muted">
          <code>optional</code>, <code>deferred</code>, the <code>reloading</code> slot of{' '}
          <code>&lt;Deferred&gt;</code> and <code>usePrefetch</code>. This page deliberately does
          not poll, so every action in the log is one request.
        </p>
      </header>

      <section class="card">
        <div class="card-head">
          <h2>optional + WhenVisible</h2>
          <span class="chip">servedTick {page.props.servedTick}</span>
        </div>
        <p class="hint">
          The prop does not travel in the first response. When the sentinel enters the viewport,
          core asks for <code>only: ['lazy']</code> and then disconnects the observer.
        </p>
        <p>
          lazy: <code>{lazy.value ?? '—'}</code> · loaded: <code>{String(lazy.loaded)}</code> ·
          loading: <code>{String(lazy.loading)}</code>
        </p>
        <div class="spacer">scroll: the sentinel is right below</div>
        <WhenVisible data="lazy" fallback={<p class="muted">Not requested yet: scroll here.</p>}>
          <p class="ok">
            Arrived: <code>{page.props.lazy}</code>
          </p>
        </WhenVisible>
      </section>

      <section class="card">
        <div class="card-head">
          <h2>deferred + Deferred</h2>
          <span class="chip">stats</span>
        </div>
        <Deferred
          data="stats"
          fallback={<p class="muted">The server has not computed stats yet: the fallback is on screen.</p>}
        >
          {(slot) => (
            <>
              <dl class="stats">
                <div>
                  <dt>users</dt>
                  <dd>{stats.value?.users}</dd>
                </div>
                <div>
                  <dt>countries</dt>
                  <dd>{stats.value?.countries}</dd>
                </div>
                <div>
                  <dt>uptime</dt>
                  <dd>{stats.value?.uptime}</dd>
                </div>
                <div>
                  <dt>computedTick</dt>
                  <dd>{stats.value?.computedTick}</dd>
                </div>
              </dl>
              <p class="hint">
                reloading: <code>{String(slot.reloading)}</code> · <code>computedTick</code> changes
                every time the server recomputes the prop.
              </p>
            </>
          )}
        </Deferred>
        <div class="row">
          <button
            type="button"
            class="button ghost"
            onClick={() => router.reload({ only: ['stats'] })}
            disabled={stats.loading}
          >
            Reload stats only
          </button>
        </div>
      </section>

      <section class="card">
        <div class="card-head">
          <h2>Deferred re-defers</h2>
          <span class="chip">2 requests</span>
        </div>
        <p class="muted">
          core adds the deferred props to <strong>every visit</strong> (reload included), even when
          they are already in <code>props</code>. Asking for <code>message</code> also fires a{' '}
          <code>stats</code> request: the second one feeds <code>reloading</code>.
        </p>
        <div class="row">
          <button type="button" class="button ghost" onClick={() => router.reload({ only: ['message'] })}>
            Reload message only
          </button>
          <Link href="/labs/props" class="button ghost">
            Link to this same page
          </Link>
        </div>
        <p class="hint">
          Watch the log: <code>only=message</code> and right after <code>only=stats</code>. That is
          why <code>/labs</code> declares no deferred props: a poll there would cost two requests per
          tick.
        </p>
      </section>

      <section class="card">
        <div class="card-head">
          <h2>usePrefetch('/feed')</h2>
          <span class="chip">{prefetch.isPrefetched() ? 'cached' : 'no cache'}</span>
        </div>
        <p>
          isPrefetched: <code>{String(prefetch.isPrefetched())}</code> · isPrefetching:{' '}
          <code>{String(prefetch.isPrefetching())}</code> · lastUpdatedAt: <code>{updatedAt()}</code>
        </p>
        <p class="hint">
          The hook takes the <strong>target</strong>: it watches the <code>/feed</code> cache, not
          this page's. Hover the link to prefetch it; the log marks a <code>PREFETCH</code>.
        </p>
        <div class="row">
          <Link href="/feed" prefetch="hover" class="button ghost">
            Hover: prefetch /feed
          </Link>
          <button type="button" class="button ghost" onClick={() => prefetch.flush()}>
            Clear cache
          </button>
        </div>
      </section>

      <InertiaLog open />
    </>
  )
}

Props.layout = Layout
