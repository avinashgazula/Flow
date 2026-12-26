import { defineConfig, devices, type Project } from '@playwright/test'

/* Browser tests: the production build (dist/, made by `npm run build`) served by `vite preview`, in the browser of someone who has used it a while (e2e/visitor.ts).
   `npm run e2e` runs Chromium, the one browser every machine here has; CI runs each of the three in its own job with
   E2E_BROWSERS=chromium|firefox|webkit. Each browser is tried as a desktop window and as a phone. */

const port = Number(process.env.E2E_PORT ?? 4783)
const browsers = (process.env.E2E_BROWSERS ?? 'chromium').split(',').map((b) => b.trim())

// The preinstalled Chromium here is found by Playwright itself; an odd machine can point at its own build.
const executablePath = process.env.E2E_CHROMIUM_PATH

// Firefox floats its own Picture-in-Picture toggle over a playing video, where the player's menus open, and takes the click
// meant for a menu row. It is the browser's own control, not the site's.
// The playback matrix listens to the sound through Web Audio, which Firefox keeps suspended until it is allowed to autoplay.
const firefoxPrefs = { 'media.videocontrols.picture-in-picture.video-toggle.enabled': false, 'media.autoplay.default': 0, 'media.autoplay.blocking_policy': 0 }

const engines: Record<string, { desktop: Project['use']; phone: Project['use'] }> = {
  chromium: {
    desktop: { ...devices['Desktop Chrome'], viewport: { width: 1440, height: 900 }, launchOptions: { executablePath } },
    phone: { ...devices['Pixel 7'], viewport: { width: 390, height: 844 }, launchOptions: { executablePath } },
  },
  firefox: {
    desktop: { ...devices['Desktop Firefox'], viewport: { width: 1440, height: 900 }, launchOptions: { firefoxUserPrefs: firefoxPrefs } },
    // Firefox has no mobile emulation; a narrow viewport with touch is what the phone layout reads.
    phone: { ...devices['Desktop Firefox'], viewport: { width: 390, height: 844 }, hasTouch: false, launchOptions: { firefoxUserPrefs: firefoxPrefs } },
  },
  webkit: {
    desktop: { ...devices['Desktop Safari'], viewport: { width: 1440, height: 900 } },
    phone: { ...devices['iPhone 14'], viewport: { width: 390, height: 844 } },
  },
}

// speed is e2e/speed, which times two builds against each other in Chromium and checks nothing, so it only runs when it is asked for.
const suite = process.env.E2E_SUITE
const leftOut = suite === 'speed' ? [] : suite === 'site' ? ['**/media/**', '**/speed/**'] : ['**/speed/**']

// A project's own testIgnore takes the place of the one for all, so the phone's repeats it.
const projects: Project[] = browsers.flatMap((browser) => {
  const use = engines[browser]
  if (!use) throw new Error(`E2E_BROWSERS names an unknown browser: ${browser}`)
  return [
    { name: `${browser}-desktop`, use: use.desktop, metadata: { phone: false } },
    { name: `${browser}-phone`, use: use.phone, metadata: { phone: true }, testIgnore: [...leftOut, '**/media/**'] },
  ]
})

export default defineConfig({
  testDir: './e2e',
  // E2E_SUITE=site runs the site's tests, media the playback matrix (e2e/media, which needs the clips from npm run e2e-media-fixtures); unset runs both.
  testMatch: suite === 'media' ? '**/media/*.spec.ts' : suite === 'speed' ? '**/speed/*.spec.ts' : '**/*.spec.ts',
  testIgnore: leftOut,
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  // No blanket retries: a test that needs one is a flake, and CI lists it in the job summary.
  retries: process.env.CI ? 1 : 0,
  workers: process.env.CI ? 2 : undefined,
  timeout: 45_000,
  expect: { timeout: 10_000 },
  reporter: process.env.CI ? [['list'], ['html', { open: 'never' }], ['json', { outputFile: 'test-results/results.json' }]] : [['list']],
  use: {
    baseURL: `http://localhost:${port}`,
    trace: 'on-first-retry',
    screenshot: 'only-on-failure',
    locale: 'en-US',
    timezoneId: 'UTC',
    colorScheme: 'light',
  },
  projects,
  webServer: {
    command: `npx vite preview --port ${port} --strictPort --host localhost${process.env.E2E_DIST ? ` --outDir ${process.env.E2E_DIST}` : ''}`,
    url: `http://localhost:${port}/`,
    reuseExistingServer: false,
    timeout: 60_000,
  },
})
