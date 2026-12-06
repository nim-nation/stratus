import { For } from 'solid-js'
import { Head, InfiniteScroll, router } from '@nimgular/drift'
import Layout from '../views/Layout'

type Post = { id: number; title: string; author: string }

export default function Feed(props: { posts?: { data: Post[] } }) {
  return (
    <>
      <Head title="Feed" />
      <header class="page-head">
        <h1>Feed</h1>
        <p class="muted">
          Scroll to the end. The server sends <code>scrollProps</code>; core merges each page into
          <code>posts.data</code>.
        </p>
        <button
          type="button"
          onClick={() => router.reload({ only: ['posts'], reset: ['posts'] })}
        >
          Reset the feed
        </button>
      </header>

      <InfiniteScroll data="posts" as="ul">
        <For each={props.posts?.data ?? []}>
          {(post) => (
            <li>
              <span class="num">{post.id}</span>
              <strong>{post.title}</strong>
              <span>{post.author}</span>
            </li>
          )}
        </For>
      </InfiniteScroll>
    </>
  )
}

Feed.layout = Layout