import type { JSX } from '@solidjs/web'

type HelloErrorProps = {
  status?: number
  message?: string
  detail?: string
}

/**
 * The hello example's error page. It deliberately has no Layout: the shared
 * layout links to routes this minimal server does not mount, so an error page
 * there would reintroduce dead links. Same component name ("Error"), less
 * surface.
 */
export default function HelloError(props: HelloErrorProps): JSX.Element {
  return (
    <div class="shell hello">
      <main class="page">
        <section class="hero">
          <p class="eyebrow">hello · error {props.status ?? 500}</p>
          <h1>{props.message ?? 'Something went wrong'}</h1>
          <p class="lede">{props.detail ?? 'The page could not be loaded.'}</p>
          <a class="button" href="/">
            Back home
          </a>
        </section>
      </main>
      <footer class="foot">
        Nimony · <code>stratus/http/inertia</code> · drift
      </footer>
    </div>
  )
}