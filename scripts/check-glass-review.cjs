// Run against the generated report. Requires playwright-core and local Chrome.
const assert = require("node:assert/strict")
const path = require("node:path")
const { existsSync, readFileSync } = require("node:fs")
const { pathToFileURL } = require("node:url")
const { chromium } = require("playwright-core")

async function run() {
  const root = path.resolve(process.argv[2] || "dist/LoomGlass Hybrid")
  const report = JSON.parse(readFileSync(path.join(root, "metrics.json")))
  let total = 0
  for (const scene of report.scenes) {
    for (const mode of Object.values(scene.modes)) {
      for (const [, a, b] of mode.frames) {
        for (const name of [a, b]) assert(existsSync(path.join(root, "frames", name)), name)
        total++
      }
    }
  }
  assert.equal(total, report.images)
  const browser = await chromium.launch({ channel: "chrome", headless: true })
  try {
    const page = await browser.newPage({ viewport: { width: 1360, height: 990 }, colorScheme: "light" })
    const errors = []
    page.on("pageerror", error => errors.push(error.message))
    page.on("requestfailed", r => {
      if (r.failure()?.errorText !== "net::ERR_ABORTED") errors.push(r.url())
    })
    page.setDefaultTimeout(6000)
    await page.goto(pathToFileURL(path.join(root, "index.html")).href)
    const images = async () => page.evaluate(async () => {
      const list = [...document.querySelectorAll("#before,#after")]
      await Promise.all(list.map(image => image.decode()))
      return list.map(item => item.naturalWidth)
    })
    assert.equal(await page.locator("#scene option").count(), 30)
    assert.equal(await page.locator("#timeRows tr").count(), 30)
    assert.deepEqual(await images(), [912, 912])
    if (process.argv[3]) await page.screenshot({ path: path.join(process.argv[3], "desktop.png") })
    for (const s of report.scenes) {
      await page.selectOption("#scene", s.name)
      for (const mode of ["dark", "reduced", "light"]) {
        await page.click('[data-mode="' + mode + '"]')
        const size = s.fps === 120 ? 1720 : 912
        assert.deepEqual(await images(), [size, size])
        assert.equal(await page.locator("#play").isDisabled(), s.modes[mode].frames.length === 3)
      }
    }
    await page.click('[data-jump="GlassSlideToConfirm:18"]')
    assert.match(await page.innerText("#note"), /100% → 0%/)
    await page.click("#prev")
    assert.match(await page.innerText("#frameStatus"), /一致/)
    await page.click("#next")
    assert.match(await page.innerText("#frameStatus"), /变化/)
    await page.click("#diff")
    assert(await page.locator("#delta").isVisible())
    await page.locator("#delta").evaluate(img=>img.decode())
    if (process.argv[3]) await page.screenshot({ path: path.join(process.argv[3], "difference.png") })
    await page.click("#diff")
    await page.click("#zoom")
    await page.click("#play")
    await page.waitForFunction(() => Number(document.querySelector("#slider").value) > 18)
    if ((await page.innerText("#play")) === "暂停") await page.click("#play")
    await page.selectOption("#subset", "diff")
    assert.equal(await page.locator("#timeRows tr").count(), report.scenes.filter(s => s.changed).length)
    for (const hz of Object.keys(report.clocks)) {
      await page.selectOption("#hz", hz)
      assert.equal(await page.locator("#clockRows tr").count(), 31)
    }
    if (report.movies[0]) {
      await page.waitForFunction(() => [...document.querySelectorAll("video")].every(v => v.readyState >= 1))
      assert.equal(await page.locator("video").count(), 2)
    }
    await page.locator("#timeRows button").last().click()
    await page.click("#zoom")
    await page.setViewportSize({ width: 390, height: 844 })
    await page.emulateMedia({ colorScheme: "dark" })
    await page.click('[data-mode="dark"]')
    await images()
    assert(await page.evaluate(() => document.body.scrollWidth <= window.innerWidth))
    if (process.argv[3]) {
      await page.evaluate(() => window.scrollTo(0, 0))
      await page.screenshot({ path: path.join(process.argv[3], "compact.png") })
    }
    assert.deepEqual(errors, [])
    console.log("Verified 30 scenes, 90 mode changes,", total, "pairs and", Object.keys(report.clocks), "Hz tables.")
  } finally {
    await browser.close()
  }
}
run().catch(error => { console.error(error); process.exitCode = 1 })
