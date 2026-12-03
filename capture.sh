#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export PROJECT_DIR
cd "$PROJECT_DIR"

run_timed() {
  /usr/bin/time -p "$@"
}

if [[ -z "${CAPTURE_URL:-}" || -z "${CAPTURE_DIR:-}" ]]; then
  echo 'Set CAPTURE_URL and CAPTURE_DIR.' >&2
  exit 1
fi

run_timed mkdir -p "$CAPTURE_DIR"
run_timed node - <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const { createRequire } = require('node:module')
const { performance } = require('node:perf_hooks')

const output = path.resolve(process.env.CAPTURE_DIR)
const project = path.resolve(process.env.PROJECT_DIR)
if (output === project || output.startsWith(project + path.sep)) {
  console.error('CAPTURE_DIR must be outside the project source directory.')
  process.exitCode = 1
} else {
  const runtime = path.join(process.env.HOME, '.local/share/omgithub-playwright')
  const require = createRequire(path.join(runtime, 'package.json'))
  const { chromium } = require('playwright')
  const configPath = path.join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json')
  const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
  if (process.platform === 'linux') {
    process.env.DISPLAY ||= ':' + fs.readFileSync(path.join(runtime, 'display'), 'utf8').trim()
  }
  const url = process.env.CAPTURE_URL
  const origin = new URL(url).origin
  const timed = async (label, fn) => {
    const begin = performance.now()
    try { return await fn() }
    finally { console.log(`${label}: ${(performance.now() - begin).toFixed(0)}ms`) }
  }
  const temporary = error => Object.assign(error instanceof Error ? error : new Error(String(error)), { exitCode: 75 })
  let browser
  ;(async () => {
    try {
      browser = await timed('Browser launch', () => chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(temporary))
      for (const [name, width, height] of [['desktop', 1280, 800], ['mobile', 390, 844]]) {
        const page = await timed(`${name} page setup`, () => browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(temporary))
        page.setDefaultTimeout(20000)
        const defects = []
        page.on('pageerror', error => defects.push(`Page error: ${error.message}`))
        page.on('response', response => {
          if (new URL(response.url()).origin !== origin || response.status() < 400) return
          defects.push(`HTTP ${response.status()} for ${response.url()}`)
        })
        let response
        try {
          response = await timed(`${name} navigation`, () => page.goto(url, { waitUntil: 'domcontentloaded', timeout: 45000 }))
        } catch (error) { throw temporary(error) }
        if (!response || !response.ok()) {
          const status = response && response.status()
          const error = new Error(`Preview navigation failed${status ? ` with HTTP ${status}` : ''}: ${url}`)
          error.exitCode = status && status < 500 && status !== 408 && status !== 429 ? 1 : 75
          throw error
        }
        await page.locator('body').waitFor({ state: 'visible', timeout: 15000 }).catch(error => {
          throw new Error(`Rendered page body did not become visible (${name}): ${error.message}`)
        })
        try {
          await page.waitForFunction(() => {
            const body = document.body
            return Boolean(body && (body.innerText.trim() || body.querySelector('canvas,svg,img,video,[role="application"]')))
          }, { timeout: 15000 })
        } catch {
          throw new Error(`No rendered text or visual application content was found (${name}).`)
        }
        await page.evaluate(() => document.fonts?.ready)
        await page.waitForTimeout(500)
        await timed(`${name} screenshot`, () => page.screenshot({
          path: path.join(output, `final-${name}.png`),
          fullPage: false,
          animations: 'disabled',
          timeout: 30000
        }).catch(temporary))
        await page.close().catch(error => { throw temporary(error) })
        if (defects.length) throw new Error(`${name} rendering defects: ${defects.join('; ')}`)
      }
    } catch (error) {
      console.error(error)
      process.exitCode = error.exitCode || 1
    } finally {
      if (browser) {
        try { await timed('Browser close', () => browser.close()) }
        catch (error) { console.error(error); process.exitCode ||= 75 }
      }
    }
  })().catch(error => { console.error(error); process.exitCode = error.exitCode || 1 })
}
NODE
