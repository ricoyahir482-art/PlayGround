#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL.}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory.}"
RUNTIME_DIR="${RUNTIME_DIR:-$PROJECT_DIR/.omgithub/scripts}"

/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p node --input-type=module - "$RUNTIME_DIR" <<'NODE'
import { createRequire } from 'node:module'
import { mkdirSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'

const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const require = createRequire(join(runtime, 'package.json'))
const { chromium } = require('playwright')
const config = JSON.parse(await readFile(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
if (process.platform === 'linux') process.env.DISPLAY ||= ':' + (await readFile(join(runtime, 'display'), 'utf8')).trim()
const url = process.env.CAPTURE_URL
const output = process.env.CAPTURE_DIR
mkdirSync(output, { recursive: true })
let browser
let exitCode = 0
const temporary = error => Object.assign(error instanceof Error ? error : new Error(String(error)), { exitCode: 75 })
try {
  try {
    browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 })
  } catch (error) {
    throw temporary(`Browser launch failed: ${error.message}`)
  }
  for (const [name, width, height] of [['desktop', 1280, 900], ['mobile', 390, 844]]) {
    let page
    try {
      page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 })
    } catch (error) {
      throw temporary(`Could not create ${name} page: ${error.message}`)
    }
    page.setDefaultTimeout(30000)
    const pageErrors = []
    const failedResponses = []
    page.on('pageerror', error => pageErrors.push(error.message))
    page.on('response', resource => {
      if (resource.status() >= 400 && new URL(resource.url()).origin === new URL(url).origin) {
        failedResponses.push(`HTTP ${resource.status()}: ${resource.url()}`)
      }
    })
    let response
    try {
      response = await page.goto(url, { waitUntil: 'load', timeout: 45000 })
    } catch (error) {
      throw temporary(`Navigation failed for ${name}: ${error.message}`)
    }
    if (!response) throw temporary(`No navigation response for ${name}.`)
    if (!response.ok()) {
      const status = response.status()
      if (status === 408 || status === 429 || status >= 500) throw temporary(`Preview returned HTTP ${status}.`)
      throw new Error(`Preview returned HTTP ${status}: ${url}`)
    }
    try {
      await page.locator('body').waitFor({ state: 'visible', timeout: 30000 })
      await page.waitForFunction(() => {
        const body = document.body
        const text = body?.innerText?.trim()
        const canvas = [...(body?.querySelectorAll('canvas') ?? [])].some(element => {
          const box = element.getBoundingClientRect()
          return box.width > 0 && box.height > 0
        })
        return Boolean(text || canvas)
      }, undefined, { timeout: 30000 })
      await page.waitForFunction(() => document.fonts.status === 'loaded', undefined, { timeout: 15000 })
      await page.waitForTimeout(500)
    } catch (error) {
      throw new Error(`Rendered content did not become ready in ${name}: ${error.message}`)
    }
    if (pageErrors.length) throw new Error(`JavaScript errors in ${name}: ${pageErrors.join('; ')}`)
    if (failedResponses.length) throw new Error(`Failed page resources in ${name}: ${failedResponses.join('; ')}`)
    try {
      await page.screenshot({ path: join(output, `final-${name}.png`), timeout: 30000 })
    } catch (error) {
      if (!browser.isConnected() || error.name === 'TimeoutError') throw temporary(`Screenshot capture failed in ${name}: ${error.message}`)
      throw error
    } finally {
      await page.close().catch(() => {})
    }
    console.log(`Saved ${join(output, `final-${name}.png`)} (${width}x${height})`)
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  if (browser) {
    try { await browser.close() }
    catch (error) { console.error(`Browser cleanup failed: ${error.message}`); exitCode ||= 75 }
  }
}
process.exitCode = exitCode
NODE
