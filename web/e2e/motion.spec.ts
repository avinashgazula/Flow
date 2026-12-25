import { test, expect, type Page } from './fixtures'
import { control, openSources, playFirstSource, wake } from './helpers'

async function measureMotion(page: Page, label: string, action: () => Promise<void>) {
  const start = await page.evaluate(() => performance.now())
  const frames = page.evaluate(async () => {
    const intervals: number[] = []
    let last: number | undefined
    return new Promise<number[]>((resolve) => {
      const sample = (now: number) => {
        if (last !== undefined) intervals.push(now - last)
        last = now
        if (intervals.length === 45) resolve(intervals)
        else requestAnimationFrame(sample)
      }
      requestAnimationFrame(sample)
    })
  })
  await action()
  const intervals = await frames
  const longFrames = await page.evaluate((since) => PerformanceObserver.supportedEntryTypes.includes('long-animation-frame')
    ? performance.getEntriesByType('long-animation-frame')
      .filter((entry) => entry.startTime >= since)
      .map(({ startTime, duration }) => ({ startTime, duration }))
    : null, start)
  await test.info().attach(label, {
    body: JSON.stringify({ intervals, longFrames }),
    contentType: 'application/json',
  })
}

test('samples Home, filters, sources and player controls with animations enabled', async ({ boot, page }) => {
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await boot('/')
  const hero = page.getByRole('region', { name: 'Featured titles' })
  await expect(hero.getByRole('status')).toHaveText('Title 1 of 10')
  await measureMotion(page, 'Home carousel', async () => {
    await hero.getByRole('button', { name: 'Next featured title' }).dispatchEvent('click', { detail: 1 })
    await expect(hero.getByRole('status')).toHaveText('Title 2 of 10')
  })
  const beforeScroll = await page.evaluate(() => window.scrollY)
  await measureMotion(page, 'Home shelf scroll', async () => {
    await page.evaluate(() => window.scrollBy({ top: 420, behavior: 'smooth' }))
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(beforeScroll + 300)
  })

  await boot('/explore')
  await measureMotion(page, 'Explore filters', async () => {
    await page.getByRole('button', { name: 'Filters' }).click()
    await expect(page.getByRole('dialog')).toBeVisible()
  })
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog')).toHaveCount(0)

  await boot('/title/movie/157336')
  await measureMotion(page, 'Source picker', async () => {
    await openSources(page)
    await expect(page.getByRole('dialog', { name: 'Sources for Interstellar' })).toBeVisible()
  })
  await playFirstSource(page)
  await expect(control(page, 'Close Player')).toHaveCount(0)
  await measureMotion(page, 'Player controls', async () => {
    await wake(page)
    await expect(control(page, 'Close Player')).toBeVisible()
  })
})

test('keeps the logo, the tabs and the controls on separate glass at narrow and wide widths', async ({ boot, page }) => {
  await boot('/')
  await page.evaluate(() => document.fonts.ready)
  const header = page.getByRole('banner')
  for (const width of [320, 390, 721, 768, 1440]) {
    await page.setViewportSize({ width, height: 840 })
    const layout = await header.evaluate((element) => {
      const logo = element.querySelector('[aria-label="Marquee home"] [role="img"]')!.getBoundingClientRect()
      const glass = [...element.querySelectorAll('.liquid-glass')]
        .map((surface) => surface.getBoundingClientRect())
        .filter((box) => box.width > 0)
      return {
        capsules: glass.length,
        holdsLogo: !!glass[0] && glass[0].left + 8 <= logo.left && logo.right + 8 <= glass[0].right,
        keepsGaps: glass.every((box, i) => i === 0 || glass[i - 1]!.right + 4 <= box.left),
        staysInView: glass.every((box) => box.left >= 0 && box.right <= window.innerWidth),
      }
    })
    expect(layout, `header at ${width}px`).toEqual({
      capsules: width > 720 ? 3 : 2,
      holdsLogo: true,
      keepsGaps: true,
      staysInView: true,
    })
  }
})

test('moves the glass selection on a pointer navigation and snaps with reduced motion', async ({ boot, page }, info) => {
  const phone = info.project.metadata.phone
  const nav = page.getByRole('navigation', { name: phone ? 'Tabs' : 'Main', exact: true })
  await boot('/')
  await expect(nav.getByRole('link', { name: 'Home' })).toHaveAttribute('aria-current', 'page')
  await expect(nav.locator('[data-glass-selection]')).toBeAttached()

  const selectionMoves = () => page.evaluate(async (phone) => {
    const nav = document.querySelector(`nav[aria-label="${phone ? 'Tabs' : 'Main'}"]`)
    let moved = false
    for (let frame = 0; frame < 60; frame++) {
      await new Promise(requestAnimationFrame)
      const marker = nav?.querySelector('[data-glass-selection]')
      if (marker && getComputedStyle(marker).transform !== 'none') moved = true
    }
    return moved
  }, phone)

  const movement = selectionMoves()
  await measureMotion(page, 'Glass navigation', async () => {
    await nav.getByRole('link', { name: 'Explore' }).click()
    await expect(nav.getByRole('link', { name: 'Explore' })).toHaveAttribute('aria-current', 'page')
  })
  expect(await movement).toBe(true)

  await page.emulateMedia({ reducedMotion: 'reduce' })
  await boot('/explore')
  await expect(nav.locator('[data-glass-selection]')).toBeAttached()
  const reduced = selectionMoves()
  await nav.getByRole('link', { name: 'Home' }).click()
  await expect(nav.getByRole('link', { name: 'Home' })).toHaveAttribute('aria-current', 'page')
  expect(await reduced).toBe(false)
})

for (const reducedMotion of ['no-preference', 'reduce'] as const) {
  test(`a second finger leaves the carousel swipe intact with ${reducedMotion}`, async ({ boot, page, context, browserName }, info) => {
    test.skip(browserName !== 'chromium' || !info.project.metadata.phone, 'Uses Chromium touch input')
    await page.emulateMedia({ reducedMotion })
    await boot('/')
    const hero = page.getByRole('region', { name: 'Featured titles' })
    const position = hero.getByRole('status')
    await expect(position).toHaveText('Title 1 of 10')

    const primary = { id: 1, x: 320, y: 170 }
    const secondary = { id: 2, x: 300, y: 220 }
    await expect.poll(() => hero.evaluate((element, { x, y }) => element.contains(document.elementFromPoint(x, y)), primary)).toBe(true)

    const cdp = await context.newCDPSession(page)
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [primary] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ ...primary, x: 256 }] })
    await expect(hero).toHaveAttribute('data-phase', 'drag')

    const slide = hero.locator('[data-current]')
    const frameX = (await hero.boundingBox())!.x
    const x = (await slide.boundingBox())!.x
    expect(x - frameX).toBeCloseTo(reducedMotion === 'reduce' ? 0 : -64)

    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ ...primary, x: 256 }, secondary] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [secondary] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ ...primary, x: 50 }] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
    await expect(position).toHaveText('Title 2 of 10')
    await expect(hero).toHaveAttribute('data-phase', 'idle')
    expect((await slide.boundingBox())!.x).toBeCloseTo(frameX)

    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [primary] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ ...primary, x: 252 }] })
    await expect(hero).toHaveAttribute('data-phase', 'drag')
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchCancel', touchPoints: [] })
    await expect(hero).toHaveAttribute('data-phase', 'idle')
    await expect(position).toHaveText('Title 2 of 10')
    expect(await hero.locator('[aria-hidden="true"][inert]').evaluateAll((slides) =>
      slides.every((candidate) => getComputedStyle(candidate).visibility === 'hidden'))).toBe(true)
  })
}

for (const reducedMotion of ['no-preference', 'reduce'] as const) {
  test(`mobile Filters sheet swipe respects ${reducedMotion} motion and continues smoothly on dismiss`, async ({ boot, page, context, browserName }, info) => {
    test.skip(browserName !== 'chromium' || !info.project.metadata.phone, 'Uses Chromium touch input')
    await page.emulateMedia({ reducedMotion })
    await boot('/explore')

    await page.getByRole('button', { name: 'Filters' }).click()
    const dialog = page.getByRole('dialog', { name: 'Filters' })
    await expect(dialog).toBeVisible()
    // Let the entrance settle cleanly before swiping.
    await expect.poll(async () => (await dialog.boundingBox())!.y).toBeGreaterThan(0)
    await page.waitForTimeout(420)

    const openBox = (await dialog.boundingBox())!
    const header = dialog.locator('header')
    const headerBox = (await header.boundingBox())!
    const x = Math.round(headerBox.x + headerBox.width * 0.4)
    const y0 = Math.round(headerBox.y + headerBox.height * 0.5)

    const cdp = await context.newCDPSession(page)
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ id: 1, x, y: y0 }] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ id: 1, x, y: y0 + 16 }] })
    // Hold briefly so the partial drag stays well below the 0.4 px/ms flick-dismiss velocity threshold.
    await page.waitForTimeout(260)
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ id: 1, x, y: y0 + 48 }] })

    if (reducedMotion === 'reduce') {
      await page.evaluate(() => new Promise(requestAnimationFrame))
      expect((await dialog.boundingBox())!.y).toBeCloseTo(openBox.y, 1)
    } else {
      await expect.poll(async () => (await dialog.boundingBox())!.y - openBox.y).toBeGreaterThan(36)
    }

    // Release gently below threshold: returns smoothly to open position without closing.
    await page.waitForTimeout(60)
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
    await expect(dialog).toBeVisible()
    await expect.poll(async () => (await dialog.boundingBox())?.y ?? 0).toBeCloseTo(openBox.y, 1)

    // Now swipe far enough downward to dismiss: never snaps back above open + 120px while exiting.
    const yDismiss = Math.min(openBox.height * 0.4 + y0, y0 + 260)
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ id: 1, x, y: y0 }] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ id: 1, x, y: y0 + 80 }] })
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ id: 1, x, y: yDismiss }] })
    let beforeEnd = openBox.y
    if (reducedMotion === 'reduce') {
      await page.evaluate(() => new Promise(requestAnimationFrame))
      beforeEnd = (await dialog.boundingBox())!.y
      expect(beforeEnd).toBeCloseTo(openBox.y, 1)
    } else {
      await expect.poll(async () => {
        beforeEnd = (await dialog.boundingBox())!.y
        return beforeEnd - openBox.y
      }).toBeGreaterThan(120)
    }

    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
    if (reducedMotion === 'no-preference') {
      // Sample next frame while exiting: must keep moving downward rather than snapping back to openBox.y.
      const exitY = await dialog.evaluate(
        (el) =>
          new Promise<number>((resolve) =>
            requestAnimationFrame(() => resolve(el.getBoundingClientRect().y)),
          ),
      ).catch(() => null)
      if (exitY !== null) expect(exitY).toBeGreaterThanOrEqual(beforeEnd - 4)
    }
    await expect(dialog).toHaveCount(0)
  })
}

test('the dock and its pane move only in ways a browser can animate off the page\'s own thread', async ({ boot, page }, info) => {
  test.skip(!info.project.metadata.phone, 'the dock is a phone\'s')
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await boot('/')
  const dock = page.getByRole('navigation', { name: 'Tabs' })
  // Collected as each one starts, since they last a third of a second.
  const moves = async (act: () => Promise<void>) => {
    await dock.evaluate((nav) => {
      const seen = new Map<Animation, { properties: string[]; easing: string }>()
      const look = () => {
        for (const a of nav.getAnimations({ subtree: true })) {
          const effect = a.effect as KeyframeEffect
          const own = new Set(['offset', 'computedOffset', 'easing', 'composite'])
          seen.set(a, { properties: [...new Set(effect.getKeyframes().flatMap((k) => Object.keys(k)))].filter((k) => !own.has(k)), easing: `${effect.getTiming().easing} ${effect.getKeyframes().map((k) => k.easing).join(' ')}` })
        }
        ;(window as unknown as { moves: unknown[] }).moves = [...seen.values()]
        requestAnimationFrame(look)
      }
      look()
    })
    await act()
    await page.waitForTimeout(400)
    return page.evaluate(() => (window as unknown as { moves: { properties: string[]; easing: string }[] }).moves)
  }
  const check = (found: { properties: string[]; easing: string }[]) => {
    const moving = found.filter((x) => x.properties.some((p) => !/color/i.test(p)))
    expect(moving.length).toBeGreaterThan(0)
    for (const { properties, easing } of moving) {
      expect(properties.filter((p) => !['transform', 'opacity', 'scale'].includes(p) && !/color/i.test(p))).toEqual([])
      expect(easing).not.toContain('linear(')
    }
  }
  check(await moves(() => dock.getByRole('link', { name: 'Library' }).click()))
  await expect(page).toHaveURL(/library/)
  check(await moves(async () => {
    await page.evaluate(() => window.scrollTo(0, 500))
    await expect(dock).toHaveAttribute('data-compact', '')
  }))
  // Shrunk, one tap brings the tabs back and goes nowhere.
  await dock.getByRole('link', { name: 'Library. Show all tabs' }).click()
  await expect(dock).not.toHaveAttribute('data-compact')
  await expect(page).toHaveURL(/library/)
})
