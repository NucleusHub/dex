import test from 'node:test'
import assert from 'node:assert/strict'
import { syncRunning, statusOf } from './state.js'

test('a sync that stopped reporting is not running any more', () => {
  const now = Date.now()
  assert.ok(syncRunning({ status: 'running', updatedAt: new Date(now - 60_000) }, now))
  assert.ok(!syncRunning({ status: 'running', updatedAt: new Date(now - 3600_000) }, now))
  assert.ok(!syncRunning({ status: 'idle', updatedAt: new Date(now) }, now))
  assert.equal(statusOf({ status: 'running', updatedAt: new Date(now - 3600_000) }), 'idle')
  assert.equal(statusOf({ status: 'error' }), 'error')
  assert.equal(statusOf(null), 'idle')
})
