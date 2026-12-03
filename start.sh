#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
DIST_DIR="$PROJECT_DIR/dist"

run_timed() {
  /usr/bin/time -p "$@"
}

if [[ -f "$PROJECT_DIR/package.json" ]]; then
  if [[ -f "$PROJECT_DIR/package-lock.json" ]]; then
    run_timed npm ci --no-audit --no-fund
  elif [[ -f "$PROJECT_DIR/npm-shrinkwrap.json" ]]; then
    run_timed npm ci --no-audit --no-fund
  else
    run_timed npm install --no-audit --no-fund
  fi
  run_timed npm run build --if-present

  if [[ ! -f "$DIST_DIR/index.html" ]]; then
    for candidate in "$PROJECT_DIR/build" "$PROJECT_DIR/out" "$PROJECT_DIR/public"; do
      if [[ -f "$candidate/index.html" ]]; then
        run_timed rm -rf "$DIST_DIR"
        run_timed mkdir -p "$DIST_DIR"
        run_timed cp -a "$candidate/." "$DIST_DIR/"
        break
      fi
    done
  fi
elif [[ -f "$PROJECT_DIR/index.html" ]]; then
  run_timed mkdir -p "$DIST_DIR"
  run_timed cp "$PROJECT_DIR/index.html" "$DIST_DIR/index.html"
  for asset_dir in assets; do
    if [[ -d "$PROJECT_DIR/$asset_dir" ]]; then
      run_timed cp -a "$PROJECT_DIR/$asset_dir" "$DIST_DIR/"
    fi
  done
fi

if [[ ! -f "$DIST_DIR/index.html" ]]; then
  run_timed mkdir -p "$DIST_DIR"
  cat > "$DIST_DIR/index.html" <<'HTML'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#18251d">
  <title>PlayGround · Project setup</title>
  <style>
    :root{color-scheme:dark;font:16px/1.6 system-ui,sans-serif;background:#101914;color:#ecf0e5}
    *{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px}
    main{width:min(720px,100%);padding:clamp(24px,6vw,52px);border:1px solid #536447;border-radius:20px;background:linear-gradient(145deg,#263528,#18231c);box-shadow:0 24px 80px #0008}
    .eyebrow{color:#d8aa62;text-transform:uppercase;letter-spacing:.18em;font-size:.75rem;font-weight:800}
    h1{font-size:clamp(2rem,7vw,3.8rem);line-height:1.04;margin:.7rem 0 1rem;color:#f5e8c9}
    p{color:#c3cdbd}.status{display:inline-flex;align-items:center;gap:10px;border:1px solid #4d634b;border-radius:999px;padding:7px 12px;color:#dce7d4;font-size:.9rem}
    .dot{width:9px;height:9px;border-radius:50%;background:#dfad59;box-shadow:0 0 12px #dfad59}
    code{color:#f3d09a;background:#111a14;padding:2px 6px;border-radius:5px}
  </style>
</head>
<body><main>
  <span class="eyebrow">PlayGround · static preview</span>
  <h1>Project setup is ready</h1>
  <span class="status"><i class="dot"></i> Preview server is running</span>
  <p>No application entry point was present when this preview was built. Add an <code>index.html</code> or a package build that writes a static site to <code>dist/</code> to publish the app here.</p>
</main></body>
</html>
HTML
fi

META_DIR="/home/runner/work/_temp/omgithub-web"
run_timed mkdir -p "$META_DIR"
run_timed node -e 'const fs=require("node:fs"); fs.writeFileSync(process.argv[1], JSON.stringify({project:process.argv[2],directory:process.argv[3]}))' "$META_DIR/deployment-output.json" "$PROJECT_DIR" "$DIST_DIR"

export PORT DIST_DIR
run_timed node - <<'NODE'
const http = require('node:http')
const fs = require('node:fs')
const path = require('node:path')
const root = path.resolve(process.env.DIST_DIR)
const mime = {
  '.html':'text/html; charset=utf-8', '.css':'text/css; charset=utf-8',
  '.js':'text/javascript; charset=utf-8', '.mjs':'text/javascript; charset=utf-8',
  '.json':'application/json; charset=utf-8', '.svg':'image/svg+xml',
  '.png':'image/png', '.jpg':'image/jpeg', '.jpeg':'image/jpeg',
  '.webp':'image/webp', '.ico':'image/x-icon', '.woff2':'font/woff2'
}
const server = http.createServer((req, res) => {
  let pathname
  try { pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname) }
  catch { res.writeHead(400).end('Bad request'); return }
  const file = path.resolve(root, '.' + pathname)
  if (file !== root && !file.startsWith(root + path.sep)) { res.writeHead(403).end('Forbidden'); return }
  let target = file
  try { if (fs.statSync(target).isDirectory()) target = path.join(target, 'index.html') }
  catch { if (!path.extname(pathname)) target = path.join(root, 'index.html') }
  fs.readFile(target, (error, content) => {
    if (error) { res.writeHead(404, {'Content-Type':'text/plain; charset=utf-8'}).end('Not found'); return }
    res.writeHead(200, {'Content-Type':mime[path.extname(target)] || 'application/octet-stream', 'Cache-Control':'no-cache'})
    res.end(content)
  })
})
server.listen(Number(process.env.PORT), '0.0.0.0', () => console.log(`Serving ${root} on port ${process.env.PORT}`))
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => server.close(() => process.exit(0)))
NODE
