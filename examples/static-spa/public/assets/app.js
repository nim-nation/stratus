// The client half of the demo: one listener, no framework. A React/Vite
// build emits the same files; the server only sees bytes.
const root = document.getElementById("root")

function render() {
  root.innerHTML = `<h1>ruta del cliente</h1><p><code>${location.pathname}</code></p>
    <p><a href="/users/42">/users/42</a> · <a href="/">/</a></p>`
}

window.addEventListener("popstate", render)
document.addEventListener("click", (event) => {
  const link = event.target.closest("a")
  if (!link || link.origin !== location.origin) return
  event.preventDefault()
  history.pushState({}, "", link.pathname)
  render()
})
render()