#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL.}" "${CAPTURE_DIR:?Set CAPTURE_DIR to an output directory.}"

/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p env CAPTURE_URL="$CAPTURE_URL" CAPTURE_DIR="$CAPTURE_DIR" node --input-type=module <<'NODE'
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
let chromium, config
try {
  const requireFromRuntime = createRequire(join(runtime, 'package.json'))
  ;({ chromium } = requireFromRuntime('playwright'))
  config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
  if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim()
} catch (error) {
  console.error(`Browser setup unavailable: ${error.message}`)
  process.exit(75)
}

const url = process.env.CAPTURE_URL
const output = process.env.CAPTURE_DIR
let parsedUrl
try { parsedUrl = new URL(url) } catch (error) {
  console.error(`Invalid CAPTURE_URL: ${error.message}`)
  process.exit(1)
}
const transient = error => Object.assign(error, { exitCode: 75 })
let browser
let exitCode = 0
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(transient)
  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(transient)
    page.setDefaultTimeout(30000)
    const defects = []
    page.on('pageerror', error => defects.push(`Page error: ${error.message}`))
    page.on('response', response => {
      try {
        if (response.status() >= 400 && new URL(response.url()).origin === parsedUrl.origin) {
          defects.push(`HTTP ${response.status()}: ${response.url()}`)
        }
      } catch {}
    })
    let response
    try {
      response = await page.goto(url, { waitUntil: 'load', timeout: 45000 })
    } catch (error) {
      throw transient(error)
    }
    if (!response?.ok()) {
      const status = response?.status()
      const temporary = !response || [408, 425, 429, 500, 502, 503, 504].includes(status)
      throw Object.assign(new Error(`Preview navigation returned HTTP ${status ?? 'no response'}`), { exitCode: temporary ? 75 : 1 })
    }
    try {
      await page.waitForFunction(() => {
        const body = document.body
        if (!body || getComputedStyle(body).visibility === 'hidden') return false
        const canvas = [...document.querySelectorAll('canvas')].some(c => c.width > 0 && c.height > 0 && c.getBoundingClientRect().width > 0 && c.getBoundingClientRect().height > 0)
        const content = (body.innerText || '').trim().length >= 10
        return canvas || content
      }, { timeout: 30000 })
      await page.evaluate(() => document.fonts?.ready)
    } catch (error) {
      if (!browser.isConnected() || error.message.includes('Target page, context or browser has been closed')) throw transient(error)
      throw Object.assign(new Error(`Rendered content did not become visible at ${url}: ${error.message}`), { exitCode: 1 })
    }

    // Start recognizable game/menu buttons so captures show active gameplay when available.
    const buttons = page.locator('button, [role="button"], input[type="button"], input[type="submit"]')
    const candidates = []
    for (const button of await buttons.all()) {
      if (!await button.isVisible() || !await button.isEnabled()) continue
      const label = (await button.innerText().catch(() => '')) || await button.getAttribute('aria-label') || ''
      if (/\b(start|play|enter the city|begin)\b/i.test(label)) candidates.push(button)
    }
    if (candidates.length === 1) {
      await candidates[0].click({ timeout: 3000 }).catch(() => {})
      await page.waitForTimeout(700)
    }
    await page.waitForTimeout(300)
    if (defects.length) throw Object.assign(new Error(`Rendering defects: ${defects.join('; ')}`), { exitCode: 1 })
    try {
      await page.screenshot({ path: join(output, `final-${name}.png`), timeout: 30000 })
    } catch (error) {
      if (!browser.isConnected() || error.name === 'TimeoutError') throw transient(error)
      throw error
    }
    console.log(`Saved ${join(output, `final-${name}.png`)} (${width}x${height})`)
    await page.close()
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  try { await browser?.close() } catch (error) {
    console.error(`Could not close capture browser: ${error.message}`)
    exitCode ||= 75
  }
}
process.exitCode = exitCode
NODE
