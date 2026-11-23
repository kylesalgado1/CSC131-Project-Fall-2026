const http = require('node:http');
const https = require('node:https');
const { getDefaultConfig } = require('expo/metro-config');

const config = getDefaultConfig(__dirname);

if (process.env.WAIT_IT_OUT_LIVE_PREVIEW === '1') {
  config.server.enhanceMiddleware = middleware => (req, res, next) => {
    const url = new URL(req.url, 'http://localhost');
    const search =
      req.method === 'GET' && url.pathname === '/preview-api/places';
    const verdict =
      req.method === 'POST' && url.pathname === '/preview-api/verdict';
    if (!search && !verdict) {
      return middleware(req, res, next);
    }

    const target = new URL(
      search ? '/places' : '/verdict',
      process.env.EXPO_PUBLIC_API_URL || 'http://localhost:3000',
    );
    if (search) {
      target.searchParams.set('q', url.searchParams.get('q') ?? '');
    }

    const transport = target.protocol === 'https:' ? https : http;
    const upstream = transport.request(
      target,
      { method: req.method, headers: { 'content-type': 'application/json' } },
      response => {
        res.writeHead(response.statusCode, {
          'content-type': 'application/json',
        });
        response.on('error', () => res.destroy());
        response.pipe(res);
      },
    );
    upstream.setTimeout(25000, () => upstream.destroy());
    upstream.on('error', () => {
      if (res.headersSent) {
        res.destroy();
        return;
      }
      res.writeHead(502, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'Backend unavailable' }));
    });
    res.on('close', () => upstream.destroy());
    req.pipe(upstream);
  };
}

module.exports = config;
