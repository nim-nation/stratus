const express = require('express');

const app = express();
const big = 'x'.repeat(1024 * 1024);

app.get('/text', (_req, res) => res.type('text/plain').send('Hello, World!'));
app.get('/json', (_req, res) => res.json({ message: 'Hello, World!' }));
app.get('/big', (_req, res) => res.type('text/plain').send(big));

app.listen(3002, () => console.log('express on 3002'));
