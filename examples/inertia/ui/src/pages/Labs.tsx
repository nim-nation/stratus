import type { JSX } from '@solidjs/web'
import { Show } from 'solid-js'
import { Form, Head, Link, useHttp, usePage, usePoll, useProp, useRemember } from '@nimgular/drift'
import Layout from '../views/Layout'
import InertiaLog from '../views/InertiaLog'

type LabsProps = {
  message: string
  servedTick: number
  sent?: string
}

export default function Labs(): JSX.Element {
  const page = usePage<LabsProps>()
  const message = useProp<string>('message')
  const [remembered, setRemembered] = useRemember({ count: 0 }, 'labs:counter')
  const poll = usePoll(5000, { only: ['message', 'servedTick'] })
  const http = useHttp<{ name: string }, { ok: boolean; received: { name: string }; servedTick: number }>(
    'post',
    '/labs/api',
    { name: 'Ada' },
  )

  return (
    <>
      <Head title="Labs" />
      <header class="page-head">
        <h1>Labs</h1>
        <p class="muted">
          The <strong>client</strong> helpers, one card each. Every button is a visit: the log at the
          bottom shows what was requested and how long it took. Server props live on{' '}
          <Link href="/labs/props">/labs/props</Link>.
        </p>
      </header>

      <div class="grid two">
        <section class="card">
          <div class="card-head">
            <h2>useProp · usePoll</h2>
            <span class="chip">{poll.polling() ? 'poll on' : 'poll off'}</span>
          </div>
          <dl class="stats">
            <div>
              <dt>message</dt>
              <dd>{message.value ?? '—'}</dd>
            </div>
            <div>
              <dt>servedTick</dt>
              <dd>{page.props.servedTick}</dd>
            </div>
            <div>
              <dt>loaded</dt>
              <dd>{String(message.loaded)}</dd>
            </div>
            <div>
              <dt>loading</dt>
              <dd>{String(message.loading)}</dd>
            </div>
          </dl>
          <p class="hint">
            Every 5 s core resends <code>only: ['message', 'servedTick']</code>. Watch{' '}
            <code>servedTick</code> climb: it is the server counter, the proof the poll landed. One
            tick, one request.
          </p>
          <div class="row">
            <button type="button" class="button ghost" onClick={() => poll.stop()} disabled={!poll.polling()}>
              Stop polling
            </button>
            <button type="button" class="button ghost" onClick={() => poll.start()} disabled={poll.polling()}>
              Start polling
            </button>
          </div>
        </section>

        <section class="card">
          <h2>useRemember</h2>
          <p>
            Value: <code>{remembered().count}</code> · key <code>labs:counter</code>
          </p>
          <p class="hint">
            Survives browser <strong>Back/Forward</strong>: the value lives in the history entry. A
            new visit (or a reload) starts from the initial value. The key avoids collisions when a
            page remembers more than one thing.
          </p>
          <div class="row">
            <button
              type="button"
              class="button ghost"
              onClick={() => setRemembered({ count: remembered().count + 1 })}
            >
              +1
            </button>
            <button type="button" class="button ghost" onClick={() => setRemembered({ count: 0 })}>
              Reset
            </button>
          </div>
        </section>

        <section class="card">
          <h2>useHttp</h2>
          <p class="hint">
            A POST to <code>/labs/api</code> that <strong>does not navigate</strong>: the response is
            decoded into <code>http.response</code>. The body sent is <code>{'{ name: "Ada" }'}</code>.
          </p>
          <div class="row">
            <button
              type="button"
              class="button ghost"
              onClick={() => http.post('/labs/api')}
              disabled={http.processing}
            >
              {http.processing ? 'Calling…' : 'POST /labs/api'}
            </button>
          </div>
          <Show when={http.response}>
            {(response) => <pre class="code">{JSON.stringify(response(), null, 2)}</pre>}
          </Show>
        </section>

        <section class="card">
          <h2>Form</h2>
          <p class="hint">
            A declarative <code>&lt;Form&gt;</code>: it reads native <code>FormData</code> and sends
            it as an Inertia visit. The server redirects to <code>/labs?sent=…</code> with the{' '}
            <code>note</code> it received.
          </p>
          <Form action="/labs/submit" method="post">
            <input name="note" value="hello from the Form" />
            <button type="submit" class="button ghost">
              Send Form
            </button>
          </Form>
          <Show when={page.props.sent}>
            {(sent) => (
              <p class="ok">
                Server received: <code>{sent()}</code>
              </p>
            )}
          </Show>
          <p class="hint">
            The 303 remounts the page, so the input returns to its initial value and the line above
            appears.
          </p>
        </section>
      </div>

      <section class="card">
        <div class="card-head">
          <h2>Server props</h2>
          <span class="hint">optional · deferred · prefetch</span>
        </div>
        <p class="muted">
          <code>WhenVisible</code>, <code>Deferred</code>, <code>usePrefetch</code> and how core
          re-defers a prop live on their own page: no poll there, so the log shows one request per
          action.
        </p>
        <div class="row">
          <Link href="/labs/props" class="button ghost">
            Open /labs/props
          </Link>
        </div>
      </section>

      <InertiaLog />
    </>
  )
}

Labs.layout = Layout
