const STALE_MS = 15 * 60 * 1000

// A sync killed by a restart leaves 'running' behind; only recent progress counts.
export function syncRunning(state, now = Date.now()) {
  return state?.status === 'running' && now - new Date(state.updatedAt ?? 0).getTime() < STALE_MS
}

export const statusOf = (state) => (state?.status === 'running' && !syncRunning(state) ? 'idle' : state?.status ?? 'idle')
