import { For, Show, createSignal } from 'solid-js'
import { Link, router } from '@nimgular/drift'
import Layout from '../views/Layout'

type Post = { id: number; title: string; author: string }
type Stats = { users: number; countries: number; uptime: string }

type HomeProps = {
  message?: string
  feed?: Post[]
  stats?: Stats
  countries?: string[]
}

export default function Home(props: HomeProps) {
  const [page, setPage] = createSignal(1)

  const loadMore = () => {
    const next = page() + 1
    setPage(next)
    router.reload({ only: ['feed'], data: { page: next } })
  }

  return (
    <>
      <section class="hero">
        <p class="eyebrow">Nimony × drift</p>
        <h1>Inertia, without the ceremony.</h1>
        <p class="lede">{props.message ?? 'A page object, two representations, one handler.'}</p>
        <div class="row">
          <Link href="/users" class="button">
            Browse users
          </Link>
          <Link href="/subscribe" class="button ghost">
            Subscribe
          </Link>
        </div>
      </section>

      <section class="grid">
        <article class="card">
          <h2>Deferred</h2>
          <Show when={props.stats} fallback={<p class="muted">The client just asked for it…</p>}>
            {(stats) => (
              <dl class="stats">
                <div>
                  <dt>Users</dt>
                  <dd>{stats().users}</dd>
                </div>
                <div>
                  <dt>Countries</dt>
                  <dd>{stats().countries}</dd>
                </div>
                <div>
                  <dt>Uptime</dt>
                  <dd>{stats().uptime}</dd>
                </div>
              </dl>
            )}
          </Show>
          <p class="hint">
            Not computed on the first paint; announced in <code>deferredProps</code>.
          </p>
        </article>

        <article class="card">
          <h2>Once</h2>
          <p class="chips">
            <For each={props.countries ?? []}>{(code) => <span class="chip">{code}</span>}</For>
          </p>
          <p class="hint">Sent once per session; later visits skip it.</p>
        </article>
      </section>

      <section class="card">
        <div class="card-head">
          <h2>Merged feed</h2>
          <span class="hint">mergeProps</span>
        </div>
        <ul class="feed">
          <For each={props.feed ?? []}>
            {(post) => (
              <li>
                <span class="num">{post.id}</span>
                <span class="title">{post.title}</span>
                <span class="by">{post.author}</span>
              </li>
            )}
          </For>
        </ul>
        <button class="button ghost" onClick={loadMore}>
          Load more
        </button>
      </section>

      <section class="card">
        <div class="card-head">
          <h2>Error pages</h2>
          <span class="hint">FaultRenderer → Error</span>
        </div>
        <p class="hint">
          A fault under <code>inertiaMiddleware</code> becomes the Error component with the
          real status, not the Inertia diagnostic modal. A 500 keeps its detail out of the page.
        </p>
        <div class="row">
          <Link href="/users/99" class="button ghost">
            404 from a handler
          </Link>
          <Link href="/admin" class="button ghost">
            403 forbidden
          </Link>
          <Link href="/boom" class="button ghost">
            500 internal
          </Link>
          <a class="button ghost" href="/missing-page">
            404 full load
          </a>
        </div>
      </section>
    </>
  )
}

Home.layout = Layout