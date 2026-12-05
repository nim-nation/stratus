import { Link } from '@nimgular/drift'
import Layout from '../../views/Layout'

type User = { id: number; name: string; role: string }

export default function UsersShow(props: { user: User }) {
  return (
    <>
      <p class="crumb">
        <Link href="/users">← Users</Link>
      </p>
      <h1>{props.user.name}</h1>
      <p class="lede">{props.user.role}</p>
      <dl class="stats">
        <div>
          <dt>id</dt>
          <dd>{props.user.id}</dd>
        </div>
        <div>
          <dt>role</dt>
          <dd>{props.user.role}</dd>
        </div>
      </dl>
    </>
  )
}

UsersShow.layout = Layout