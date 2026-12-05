import { For } from 'solid-js'
import { Link } from '@nimgular/drift'
import Layout from '../../views/Layout'

type User = { id: number; name: string; role: string }

export default function UsersIndex(props: { users?: User[]; total?: number }) {
  return (
    <>
      <header class="page-head">
        <h1>Users</h1>
        <p class="muted">{props.total ?? 0} people who shaped the machine.</p>
      </header>

      <ul class="people">
        <For each={props.users ?? []}>
          {(user) => (
            <li>
              <Link href={`/users/${user.id}`}>
                <strong>{user.name}</strong>
                <span>{user.role}</span>
              </Link>
            </li>
          )}
        </For>
      </ul>
    </>
  )
}

UsersIndex.layout = Layout