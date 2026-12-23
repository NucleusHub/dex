import test from 'node:test'
import assert from 'node:assert/strict'
import { normalizeName, seriesSlug, numberSortKey, escapeRegex } from './normalize.js'

test('latin names lose accents and punctuation', () => {
  assert.equal(normalizeName("Farfetch'd ex"), 'farfetch d ex')
  assert.equal(seriesSlug('Pokémon GO'), 'pokemon-go')
  assert.equal(seriesSlug('Scarlet & Violet'), 'scarlet-violet')
})

test('international names stay searchable', () => {
  for (const name of ['リザードン', 'ガブリアス', '리자몽', '噴火龍', 'ลิซาร์ดอน']) {
    assert.ok(normalizeName(name).length > 0, name)
    assert.ok(!normalizeName(name).includes(' '), name)
  }
  assert.ok(normalizeName('リザードンex').includes(normalizeName('リザードン')))
  assert.notEqual(normalizeName('ハ'), normalizeName('バ'))
})

test('card numbers sort by their digits', () => {
  const sorted = ['10', '2', 'TG01', '1'].sort((a, b) => (numberSortKey(a) < numberSortKey(b) ? -1 : 1))
  assert.deepEqual(sorted, ['1', '2', '10', 'TG01'])
  assert.equal(escapeRegex('a.b'), 'a\\.b')
})
