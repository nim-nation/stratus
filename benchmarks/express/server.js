const express = require('express');

const app = express();
const big = 'x'.repeat(1024 * 1024);

app.get('/text', (_req, res) => res.type('text/plain').send('Hello, World!'));
app.get('/json', (_req, res) => res.json({ message: 'Hello, World!' }));
app.get('/big', (_req, res) => res.type('text/plain').send(big));

app.get('/users/:id', (req, res) => res.json({ id: Number(req.params.id) }));

app.post('/echo', express.text({ type: '*/*', limit: '1mb' }), (req, res) => {
  res.json({ bytes: Buffer.byteLength(req.body || '', 'utf8') });
});

const mw = (req, _res, next) => {
  req.get('x-bench');
  next();
};
app.get('/mw', mw, mw, mw, (_req, res) => res.type('text/plain').send('ok'));

app.listen(3002, () => console.log('express on 3002'));
