import test from 'node:test'
import assert from 'node:assert/strict'
import { getJson } from './getJson.js'

const run = (responses) => {
  let calls = 0
  const fetcher = async () => {
    const next = responses[Math.min(calls++, responses.length - 1)]
    if (next instanceof Error) throw next
    return { ok: next < 400, status: next, json: async () => ({ calls }) }
  }
  const promise = getJson('u', { retries: 3, delay: () => 0, fetcher, wait: async () => {} })
  return { promise, calls: () => calls }
}

test('a missing page is not asked for again', async () => {
  const r = run([404])
  await assert.rejects(r.promise, /upstream 404/)
  assert.equal(r.calls(), 1)
})

test('rate limits, server errors and network failures are retried', async () => {
  const r = run([429, 500, new Error('reset'), 200])
  assert.deepEqual(await r.promise, { calls: 4 })
})

test('gives up with the last error', async () => {
  const r = run([503])
  await assert.rejects(r.promise, /upstream 503/)
  assert.equal(r.calls(), 4)
})
