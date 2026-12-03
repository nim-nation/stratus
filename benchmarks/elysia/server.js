import { Elysia } from 'elysia';

const big = 'x'.repeat(1024 * 1024);

const mw = ({ request }) => {
  request.headers.get('x-bench');
};

const withMw = new Elysia()
  .onBeforeHandle(mw)
  .onBeforeHandle(mw)
  .onBeforeHandle(mw)
  .get('/mw', () => 'ok');

new Elysia()
  .get('/text', () => 'Hello, World!')
  .get('/json', () => ({ message: 'Hello, World!' }))
  .get('/big', () => big)
  .get('/users/:id', ({ params }) => ({ id: Number(params.id) }))
  .post('/echo', ({ body }) => ({
    bytes: Buffer.byteLength(typeof body === 'string' ? body : JSON.stringify(body)),
  }))
  .use(withMw)
  .listen(3003);

console.log('elysia on 3003');
