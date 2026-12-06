import { Show } from 'solid-js'
import {
  Deferred,
  Form,
  Head,
  Link,
  useHttp,
  usePage,
  usePoll,
  usePrefetch,
  useProp,
  useRemember,
  WhenVisible,
} from '@nimgular/drift'
import Layout from '../views/Layout'

type Stats = { score: number }

export default function Labs() {
  const page = usePage<{ message: string; lazy?: string; stats?: Stats }>()
  const message = useProp<string>('message')
  const [remembered, setRemembered] = useRemember({ count: 0 })
  const poll = usePoll(5000, { only: ['message'] })
  const prefetch = usePrefetch()
  const http = useHttp<{ name: string }, { ok: boolean }>('post', '/labs/api', { name: 'Ada' })

  return (
    <>
      <Head title="Labs" />
      <header class="page-head">
        <h1>Labs</h1>
        <p class="muted">
          The small helpers: <code>useProp</code>, <code>useRemember</code>, <code>usePoll</code>,
          <code>useHttp</code>, <code>Form</code>, <code>WhenVisible</code>, <code>Deferred</code> and
          <code>usePrefetch</code>.
        </p>
      </header>

      <section class="card">
        <h2>Prop and memory</h2>
        <p>
          message: <code>{message.value}</code> · remembered count: <code>{remembered().count}</code> · polling:{' '}
          <code>{poll.polling() ? 'on' : 'off'}</code>
        </p>
        <div class="row">
          <button type="button" onClick={() => setRemembered({ count: remembered().count + 1 })}>
            +1 remembered
          </button>
          <button type="button" onClick={() => poll.stop()}>
            Stop polling
          </button>
        </div>
      </section>

      <section class="card">
        <h2>useHttp</h2>
        <p class="hint">A non-navigating POST to the server; the response is decoded into a prop.</p>
        <button type="button" onClick={() => http.post('/labs/api')} disabled={http.processing}>
          {http.processing ? 'Calling…' : 'Call /labs/api'}
        </button>
        <Show when={http.response}>{(response) => <p>Response ok: {String(response().ok)}</p>}</Show>
      </section>

      <section class="card">
        <h2>Form</h2>
        <p class="hint">Native FormData, submitted through Inertia as a POST.</p>
        <Form action="/labs/submit" method="post">
          <input name="note" value="hello from Form" />
          <button type="submit">Send Form</button>
        </Form>
      </section>

      <section class="card">
        <h2>WhenVisible and Deferred</h2>
        <WhenVisible data="lazy" fallback={<p class="muted">Scroll to load the optional prop.</p>}>
          <p>{page.props.lazy}</p>
        </WhenVisible>

        <Deferred data="stats" fallback={<p class="muted">Loading the deferred stats…</p>}>
          <p>Score: {page.props.stats?.score}</p>
        </Deferred>
      </section>

      <p class="hint">
        <Link href="/feed" prefetch="hover">
          Prefetch the feed
        </Link>{' '}
        · cached: <code>{String(prefetch.isPrefetched())}</code>
      </p>
    </>
  )
}

Labs.layout = Layout