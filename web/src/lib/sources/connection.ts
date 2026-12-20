import { needsProxy, proxied, proxyProblem, streamProxy } from './proxy'
import type { Source } from './types'

// GitHub redirects this public fixture to raw.githubusercontent.com. A nonzero range
// catches proxies that only support playback from the beginning.
const sample = 'https://github.com/avinashgazula/Flow/raw/92feee397c7e95513629738a6810761ce1e02e22/web/public/samples/flow-sample.mkv'
const signature = [0x45, 0xdf, 0xa3, 0xa3, 0x42, 0x86, 0x81, 0x01, 0x42, 0xf7, 0x81, 0x01, 0x42, 0xf2, 0x81, 0x04]

type Result = { ok: boolean; message: string }
const fail = (message: string): Result => ({ ok: false, message })

export async function checkConnection(template: string, signal: AbortSignal, source?: Source): Promise<Result> {
  const proxy = template.trim()
  if (!source && !proxy) return fail('Enter a proxy address first.')
  const problem = proxyProblem(proxy)
  if (problem) return fail(problem)
  const url = source?.url ?? sample
  const controller = new AbortController()
  const cancel = () => controller.abort()
  const timeout = setTimeout(cancel, 10000)
  signal.addEventListener('abort', cancel, { once: true })
  try {
    if (signal.aborted) return fail('Check cancelled.')
    const response = await fetch(proxied(url, proxy), {
      signal: controller.signal, credentials: 'omit', referrerPolicy: 'no-referrer', cache: 'no-store',
      headers: { Range: 'bytes=1-16' },
    })
    const hops = response.headers.get('X-Flow-Proxy-Hops') ?? ''
    if (response.status === 403 && hops.includes('not allowed')) {
      return fail(hops.includes(',') ? 'The proxy blocked a redirect. Check its allowed redirect hosts.' : 'The proxy blocked the initial host. Check its allowed hosts.')
    }
    if ([401, 403].includes(response.status)) return fail(proxy && !hops ? 'Access denied. Check the proxy credentials and allowed hosts.' : 'Access denied. Refresh the source or sign in again.')
    if ([404, 410].includes(response.status)) return fail(source ? 'File unavailable. Refresh the source list.' : 'Sample not found. Check the proxy address.')
    if (!response.ok) return fail('Request failed (HTTP ' + response.status + '). Try again later.')
    if (response.status !== 206 || !/^bytes 1-16\/(?:\d+|\*)$/i.test(response.headers.get('Content-Range') ?? '')) {
      return fail('Couldn’t verify seeking. Check byte ranges and Content-Range access.')
    }
    const reader = response.body?.getReader()
    if (!reader) return fail('No media data received.')
    let count = 0
    while (count < signature.length) {
      const { done, value } = await reader.read()
      if (done) return fail('The download stopped early. Retry the connection.')
      if (!source && value.some((byte, i) => byte !== signature[count + i])) return fail('The proxy returned the wrong sample data.')
      count += value.length
    }
    return { ok: true, message: source ? (proxy ? 'The proxy can read this file’s byte ranges.' : 'The browser can read this file’s byte ranges.') : 'The proxy followed the sample redirect and returned the requested bytes.' }
  } catch {
    if (controller.signal.aborted) return fail(signal.aborted ? 'Check cancelled.' : 'The connection timed out. Try again.')
    return fail(proxy ? 'Can’t reach the proxy. Check its address and allowed origins.' : 'The file is offline or blocks browser requests. Check your stream proxy.')
  } finally {
    clearTimeout(timeout)
    signal.removeEventListener('abort', cancel)
    cancel()
  }
}

export function checkFile(source: Source, signal: AbortSignal) {
  const template = streamProxy()
  return checkConnection(needsProxy(source.url, template) ? template : '', signal, source)
}
