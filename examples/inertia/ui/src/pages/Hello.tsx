import type { JSX } from '@solidjs/web'
import { Head } from '@nimgular/drift'

type HelloProps = {
  message?: string
}

export default function Hello(props: HelloProps): JSX.Element {
  return (
    <div class="shell hello">
      <Head title="Hello" />
      <main class="page">
        <section class="hero">
          <p class="eyebrow">hello · the smallest example</p>
          <h1>
            One handler.
            <br />
            One page object.
          </h1>
          <p class="lede">
            {props.message ?? 'A single Nimony file, a Solid component, and the Inertia protocol in between.'}
          </p>
        </section>

        <section class="grid">
          <article class="card">
            <h2>The server</h2>
            <pre class="code">{`proc home(x: Exchange) {.passive.} =
  x.respondPage(page("Hello")
    .put("message", "A single file."))`}</pre>
            <p class="hint">
              One handler answers both the first HTML paint and an Inertia JSON visit.
            </p>
          </article>

          <article class="card">
            <h2>The client</h2>
            <pre class="code">{`createInertiaApp({
  resolve: () => Hello,
  title: (t) => t ? t + ' · Nimony' : 'Nimony',
})`}</pre>
            <p class="hint">
              The minimal entry resolves one component and mounts it into <code>#app</code>.
            </p>
          </article>
        </section>

        <section class="card">
          <h2>What is not here</h2>
          <p class="muted">
            No router, no shared props, no sessions. This example exists to show the seam:
            Nimony builds the page object, drift renders it, and the same handler speaks
            HTML and JSON.
          </p>
        </section>
      </main>
      <footer class="foot">
        Nimony · <code>stratus/http/inertia</code> · drift
      </footer>
    </div>
  )
}
