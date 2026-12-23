const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

// Retries rate limits, server errors and network failures; any other status is final.
export async function getJson(url, { headers, retries, delay, fetcher = fetch, wait = sleep }) {
  let lastErr
  for (let attempt = 0; attempt <= retries; attempt++) {
    if (attempt) await wait(delay(attempt))
    let res
    try {
      res = await fetcher(url, { headers, signal: AbortSignal.timeout(30_000) })
      if (res.ok) return await res.json()
    } catch (err) {
      lastErr = err
      continue
    }
    lastErr = new Error(`upstream ${res.status}`)
    // Upstream answers keyless rate limits with 500, so 5xx is retried too.
    if (res.status !== 429 && res.status < 500) break
  }
  throw lastErr
}
