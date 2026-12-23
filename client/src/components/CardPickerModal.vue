<script setup>
import { ref, watch, computed } from 'vue'
import { useI18n } from '@core/useI18n.js'
import TemplateModal from '@core/TemplateModal.vue'
import { Spinner } from '@core/icons'
import { getCollection, searchCards } from '@/api/dex.js'
import { cardNumber } from '@/utils/format.js'

const props = defineProps({
  show: { type: Boolean, default: false },
})
const emit = defineEmits(['close', 'pick'])

const { t } = useI18n()

const scope = ref('collection')
const query = ref('')
const rows = ref([])
const loading = ref(false)
let seq = 0
// The whole collection, fetched once per opening and filtered here.
let owned = null

async function ownedCards() {
  if (owned) return owned
  const cards = []
  for (let page = 1, seen = 0; ; page++) {
    const res = await getCollection({ page, pageSize: 200 })
    seen += res.items.length
    cards.push(...res.items.map((i) => i.card).filter(Boolean))
    if (!res.items.length || seen >= res.total) return (owned = cards)
  }
}

const SCOPES = computed(() => [
  { key: 'collection', label: t('dex.picker.myCollection') },
  { key: 'catalog', label: t('dex.picker.allCards') },
])

async function run() {
  const mine = ++seq
  loading.value = true
  try {
    let next
    if (scope.value === 'catalog') {
      const q = query.value.trim()
      next = q ? (await searchCards({ q, pageSize: 60 })).results : []
    } else {
      const cards = await ownedCards()
      const q = query.value.trim().toLowerCase()
      next = cards
        .filter((c) => !q || `${c.name} ${c.number} ${c.setName}`.toLowerCase().includes(q))
        .slice(0, 120)
    }
    if (mine === seq) rows.value = next
  } catch {
    if (mine === seq) rows.value = []
  } finally {
    if (mine === seq) loading.value = false
  }
}

let timer = null
watch([query, scope], () => {
  clearTimeout(timer)
  timer = setTimeout(run, 220)
})

watch(
  () => props.show,
  (show) => {
    if (!show) return
    query.value = ''
    scope.value = 'collection'
    owned = null
    run()
  }
)
</script>

<template>
  <TemplateModal
    :show="show"
    header
    searchable
    size="lg"
    fixed-height
    :tabs="SCOPES"
    v-model:tab="scope"
    v-model:search="query"
    :title="t('dex.picker.title')"
    :search-placeholder="t('dex.picker.search')"
    z="z-[205]"
    @cancel="emit('close')"
  >
    <div v-if="loading" class="py-16 grid place-items-center text-slate-400">
      <Spinner class="w-6 h-6 animate-spin" />
    </div>

    <div v-else-if="!rows.length" class="py-16 text-center text-sm text-slate-400">
      {{ scope === 'catalog' && !query.trim() ? t('dex.picker.typeToSearch') : t('dex.picker.noCards') }}
    </div>

    <div v-else class="grid grid-cols-3 sm:grid-cols-5 md:grid-cols-6 gap-2.5">
      <button
        v-for="c in rows"
        :key="c.cardId"
        type="button"
        class="group text-left cursor-pointer rounded-lg overflow-hidden focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-500"
        :title="`${c.name} · ${c.setName}`"
        @click="emit('pick', c)"
      >
        <span class="relative block dex-card-ratio rounded-lg overflow-hidden bg-black/[0.06] dark:bg-white/[0.06]">
          <img
            v-if="c.images?.small"
            :src="c.images.small"
            :alt="c.name"
            loading="lazy"
            class="absolute inset-0 w-full h-full object-cover transition-transform duration-300 group-hover:scale-105"
          />
        </span>
        <span class="block mt-1 text-[11px] leading-tight text-slate-600 dark:text-slate-300 truncate">{{ c.name }}</span>
        <span class="block text-[10px] text-slate-400 tabular-nums truncate">{{ cardNumber(c) }} · {{ c.setName }}</span>
      </button>
    </div>
  </TemplateModal>
</template>
