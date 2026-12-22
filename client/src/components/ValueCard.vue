<script setup>
import { ref, computed, onMounted, onBeforeUnmount } from 'vue'
import { useI18n } from '@core/useI18n.js'
import { getCollectionValue } from '@/api/dex.js'
import { money, count, longDate } from '@/utils/format.js'

const { t, locale } = useI18n()

const HEIGHT = 120
const PAD = 8

const data = ref(null)
const plot = ref(null)
const width = ref(0)
const hovered = ref(null)
let observer = null

// The currency most cards are priced in; any other is listed beside it, as the two can't be added up.
const main = computed(() => data.value?.totals[0] ?? null)
const others = computed(() => data.value?.totals.slice(1) ?? [])

const points = computed(() => {
  const rows = (data.value?.history ?? [])
    .map((p) => ({ day: p.day, amount: p.totals.find((x) => x.currency === main.value?.currency)?.amount }))
    .filter((p) => p.amount != null)
  if (rows.length < 2 || !width.value) return []
  const time = (p) => Date.parse(p.day)
  const amounts = rows.map((p) => p.amount)
  const min = Math.min(...amounts)
  const span = Math.max(...amounts) - min
  const first = time(rows[0])
  const days = time(rows.at(-1)) - first
  return rows.map((p) => ({
    ...p,
    x: PAD + ((time(p) - first) / days) * (width.value - PAD * 2),
    y: span ? HEIGHT - PAD - ((p.amount - min) / span) * (HEIGHT - PAD * 2) : HEIGHT / 2,
  }))
})
const line = computed(() => points.value.map((p, i) => `${i ? 'L' : 'M'}${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(''))
const shown = computed(() => points.value[hovered.value] ?? null)

const change = computed(() => {
  const [first, last] = [points.value[0], points.value.at(-1)]
  if (!first) return null
  const amount = last.amount - first.amount
  const sign = amount > 0 ? '+' : ''
  const pct = first.amount ? ` (${sign}${new Intl.NumberFormat(locale.value, { style: 'percent', maximumFractionDigits: 1 }).format(amount / first.amount)})` : ''
  return { up: amount >= 0, text: `${sign}${money(amount, main.value.currency, locale.value)}${pct}`, since: longDate(first.day, locale.value) }
})

function onMove(e) {
  const x = e.clientX - plot.value.getBoundingClientRect().left
  let best = 0
  points.value.forEach((p, i) => { if (Math.abs(p.x - x) < Math.abs(points.value[best].x - x)) best = i })
  hovered.value = best
}
function onKey(step) {
  const last = points.value.length - 1
  hovered.value = Math.min(last, Math.max(0, (hovered.value ?? last + (step > 0 ? 0 : 1)) + step))
}

onMounted(async () => {
  observer = new ResizeObserver(([entry]) => { width.value = entry.contentRect.width })
  observer.observe(plot.value)
  // An extra on the page: without it the catalog still works.
  data.value = await getCollectionValue().catch(() => null)
})
onBeforeUnmount(() => observer?.disconnect())
</script>

<template>
  <section v-show="main" class="glass rounded-2xl p-5 flex flex-col gap-3">
    <div class="flex flex-wrap items-end justify-between gap-x-6 gap-y-2">
      <div>
        <h2 class="text-sm text-slate-500 dark:text-slate-400">{{ t('dex.value.title') }}</h2>
        <p class="text-2xl font-semibold tracking-tight mt-1">
          {{ money(main?.amount, main?.currency, locale) }}
          <span v-for="o in others" :key="o.currency" class="text-base font-normal text-slate-500 dark:text-slate-400">+ {{ money(o.amount, o.currency, locale) }}</span>
        </p>
      </div>
      <div class="text-right text-xs text-slate-500 dark:text-slate-400">
        <p v-if="change" class="text-sm font-medium tabular-nums" :class="change.up ? 'text-emerald-700 dark:text-emerald-400' : 'text-red-600 dark:text-red-400'">{{ change.text }}</p>
        <p>{{ change ? t('dex.value.since', { date: change.since }) : t('dex.value.cards', { count: count(main?.cards, locale) }) }}</p>
      </div>
    </div>

    <div
      ref="plot"
      class="relative rounded-lg focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-400"
      :tabindex="points.length ? 0 : -1"
      role="img"
      :aria-label="shown ? `${longDate(shown.day, locale)}: ${money(shown.amount, main.currency, locale)}` : change ? `${change.text}, ${t('dex.value.since', { date: change.since })}` : t('dex.value.title')"
      @pointermove="points.length && onMove($event)"
      @pointerdown="points.length && onMove($event)"
      @pointerleave="hovered = null"
      @blur="hovered = null"
      @keydown.left.prevent="points.length && onKey(-1)"
      @keydown.right.prevent="points.length && onKey(1)"
    >
      <template v-if="points.length">
        <svg :width="width" :height="HEIGHT" class="block" aria-hidden="true">
          <line v-for="y in [PAD, HEIGHT - PAD]" :key="y" x1="0" :x2="width" :y1="y" :y2="y" class="stroke-black/[0.07] dark:stroke-white/10" />
          <line v-if="shown" :x1="shown.x" :x2="shown.x" y1="0" :y2="HEIGHT" class="stroke-slate-400/70 dark:stroke-slate-500" />
          <path :d="line" fill="none" stroke-width="2" stroke-linejoin="round" stroke-linecap="round" class="stroke-indigo-500 dark:stroke-indigo-400" />
          <circle :cx="(shown ?? points.at(-1)).x" :cy="(shown ?? points.at(-1)).y" r="4" stroke-width="2" class="fill-indigo-500 dark:fill-indigo-400 stroke-white dark:stroke-[#1c1834]" />
        </svg>
        <div
          v-if="shown"
          class="absolute -top-2 px-2.5 py-1.5 rounded-lg text-xs whitespace-nowrap pointer-events-none bg-white dark:bg-slate-800 shadow-lg"
          :class="shown.x > width / 2 ? '-translate-x-full -ml-2' : 'ml-2'"
          :style="{ left: `${shown.x}px` }"
        >
          <p class="font-semibold tabular-nums">{{ money(shown.amount, main.currency, locale) }}</p>
          <p class="text-slate-500 dark:text-slate-400">{{ longDate(shown.day, locale) }}</p>
        </div>
      </template>
      <p v-else class="text-sm text-slate-500 dark:text-slate-400">{{ t('dex.value.starting') }}</p>
    </div>
  </section>
</template>
