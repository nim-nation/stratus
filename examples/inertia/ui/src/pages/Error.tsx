import type { JSX } from '@solidjs/web'
import { Show } from 'solid-js'
import { Link } from '@nimgular/drift'
import Layout from '../views/Layout'

type ErrorProps = {
  status?: number
  message?: string
  detail?: string
  requestId?: string
}

/**
 * The page a fault renders as under inertiaMiddleware. The server sends
 * status, a safe message and, below 500, the fault's own detail. A 500 never
 * carries its trace: that belongs in the log, not in the page.
 */
export default function Error(props: ErrorProps): JSX.Element {
  return (
    <section class="hero">
      <p class="eyebrow">Error {props.status ?? 500}</p>
      <h1>{props.message ?? 'Something went wrong'}</h1>
      <p class="lede">{props.detail ?? 'The page could not be loaded.'}</p>
      <Show when={props.requestId}>
        {(id) => (
          <p class="hint">
            Reference: <code>{id()}</code>
          </p>
        )}
      </Show>
      <div class="row">
        <Link href="/" class="button">
          Back home
        </Link>
      </div>
    </section>
  )
}

Error.layout = Layout