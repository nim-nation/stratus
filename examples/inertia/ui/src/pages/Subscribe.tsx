import { For, Show } from 'solid-js'
import { useForm } from '@nimgular/drift'
import Layout from '../views/Layout'

export default function Subscribe(props: { plans?: string[] }) {
  const form = useForm({ name: '', email: '' })

  return (
    <>
      <header class="page-head">
        <h1>Subscribe</h1>
        <p class="muted">A POST, errors in props.errors, and a 303 when it works.</p>
      </header>

      <div class="grid">
        <form
          class="card"
          onSubmit={(event) => {
            event.preventDefault()
            form.post('/subscribe')
          }}
        >
          <label>
            Name
            <input
              value={form.data.name}
              onInput={(event) => form.setData('name', event.currentTarget.value)}
            />
          </label>
          <Show when={form.errors.name}>{(error) => <p class="error">{error()}</p>}</Show>

          <label>
            Email
            <input
              value={form.data.email}
              onInput={(event) => form.setData('email', event.currentTarget.value)}
            />
          </label>
          <Show when={form.errors.email}>{(error) => <p class="error">{error()}</p>}</Show>

          <button class="button" type="submit" disabled={form.processing}>
            {form.processing ? 'Sending…' : 'Subscribe'}
          </button>
          <Show when={form.recentlySuccessful}>
            <p class="ok">Saved.</p>
          </Show>
        </form>

        <aside class="card">
          <h2>Plans</h2>
          <ul class="chips">
            <For each={props.plans ?? []}>{(plan) => <li class="chip">{plan}</li>}</For>
          </ul>
          <p class="hint">The form is a fine-grained Solid store; the page does not re-render.</p>
        </aside>
      </div>
    </>
  )
}

Subscribe.layout = Layout