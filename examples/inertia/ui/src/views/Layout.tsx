import type { JSX } from '@solidjs/web'
import { Link, usePage } from '@nimgular/drift'
import { Show } from 'solid-js'

export default function Layout(props: { children?: JSX.Element }) {
  const page = usePage()

  return (
    <div class="shell">
      <header class="topbar">
        <Link href="/" class="brand">
          {page.props.app ?? 'Nimony'}
        </Link>
        <nav class="nav">
          <Link href="/">Home</Link>
          <Link href="/users">Users</Link>
          <Link href="/subscribe">Subscribe</Link>
        </nav>
        <span class="who">{page.props.auth?.user ?? 'guest'}</span>
      </header>

      <Show when={page.flash.success}>{(message) => <div class="flash">{message()}</div>}</Show>

      <main class="page">{props.children}</main>

      <footer class="foot">
        Nimony · <code>stratus/http/inertia</code> · drift
      </footer>
    </div>
  )
}