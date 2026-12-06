import { For, Show } from 'solid-js'
import { Head, useForm, usePage } from '@nimgular/drift'

export default function Chat() {
  const page = usePage<{ messages: string[] }>()
  const form = useForm({ text: '' })

  const send = (event: SubmitEvent) => {
    event.preventDefault()
    form
      .transform((data) => ({ text: data.text }))
      .post('/messages', {
        onSuccess: () => form.reset(),
      })
  }

  return (
    <main class="live">
      <Head title="Live chat" />
      <h1>Live chat</h1>
      <p>
        Open this page in two tabs. The <code>messages</code> prop is live: a message sent in one
        tab appears in the other without a reload, and the sending tab does not apply its own
        broadcast twice.
      </p>

      <ul class="live-messages">
        <For each={page.props.messages ?? []}>{(message) => <li>{message}</li>}</For>
      </ul>

      <Show when={form.errors.text}>{(error) => <p class="error">{error()}</p>}</Show>

      <form onSubmit={send}>
        <input
          value={form.data.text}
          placeholder="Write a message"
          onInput={(event) => form.setData('text', event.currentTarget.value)}
        />
        <button type="submit" disabled={form.processing}>
          {form.processing ? 'Sending…' : 'Send'}
        </button>
      </form>

      <p class="hint">{page.props.messages?.length ?? 0} message(s)</p>
    </main>
  )
}