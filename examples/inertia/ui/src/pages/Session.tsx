import { For, Show } from 'solid-js'
import { Head, Link, useForm, usePage } from '@nimgular/drift'

export default function Subscribe() {
  const page = usePage<{ plans: string[] }>()
  const form = useForm({ name: '', email: '' })

  return (
    <main class="session">
      <Head title="Subscribe" />
      <h1>Subscribe</h1>
      <p>
        This form posts to a Nimony server with helm sessions. Success flashes a message across the
        redirect; validation errors survive the redirect too.
      </p>

      <Show when={page.flash.success}>
        {(message) => <p class="flash">{message()}</p>}
      </Show>

      <ul class="plans" id="plans">
        <For each={page.props.plans ?? []}>{(plan) => <li>{plan}</li>}</For>
      </ul>

      <form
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

        <button type="submit" disabled={form.processing}>
          {form.processing ? 'Sending…' : 'Subscribe'}
        </button>
      </form>

      <Link href="/fragment">Jump to the plans with a fragment</Link>
    </main>
  )
}