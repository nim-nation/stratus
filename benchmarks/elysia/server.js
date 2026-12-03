import { Elysia } from 'elysia';

const big = 'x'.repeat(1024 * 1024);

new Elysia()
  .get('/text', () => 'Hello, World!')
  .get('/json', () => ({ message: 'Hello, World!' }))
  .get('/big', () => big)
  .listen(3003);

console.log('elysia on 3003');
