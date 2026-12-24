<script setup lang="ts">
// 階層を選ぶと、見本の写真がフォルダへ入り直すデモ。フォルダ名はアプリの実際の付け方に合わせる。
import { computed, ref } from 'vue'

const props = defineProps<{ en: boolean }>()

type Key = 'maker' | 'model' | 'year' | 'date' | 'pair'
const FIELDS: { key: Key; ja: string; en: string }[] = [
  { key: 'maker', ja: 'メーカー', en: 'Maker' },
  { key: 'model', ja: '機種', en: 'Model' },
  { key: 'year', ja: '撮影年', en: 'Year' },
  { key: 'date', ja: '撮影日', en: 'Date' },
  { key: 'pair', ja: 'JPG / RAW', en: 'JPG / RAW' },
]

const CAMERAS = [
  { maker: 'SONY', model: 'ILCE-7M4', dates: ['20260711', '20260711', '20260712'] },
  { maker: 'FUJIFILM', model: 'X-T5', dates: ['20260712', '20260802', '20260802'] },
  { maker: 'NIKON_CORPORATION', model: 'NIKON_Z_8', dates: ['20260802', '20260802', '20260802'] },
]
// 空・太陽・遠い山・手前の山
const SCENES = [
  ['#ffb38a', '#fff3d6', '#c8553d', '#5b2333'],
  ['#9fd8f5', '#ffffff', '#3f8fb5', '#174a63'],
  ['#31456e', '#f7e7b4', '#1f2d50', '#0d152b'],
  ['#f7d774', '#fff8e0', '#7fa650', '#35592f'],
  ['#f3a6b8', '#fff0ea', '#a34b78', '#4c2050'],
]
const PHOTOS = CAMERAS.flatMap((c, i) =>
  c.dates.flatMap((date, j) =>
    ['jpg', 'raw'].map((pair) => ({
      id: `${i}${j}${pair}`, maker: c.maker, model: c.model, year: date.slice(0, 4), date, pair,
      scene: SCENES[(i * 3 + j) % SCENES.length],
    })),
  ),
)

const order = ref<Key[]>(['maker', 'date'])
function toggle(key: Key) {
  order.value = order.value.includes(key)
    ? order.value.filter((k) => k !== key)
    : [...order.value, key]
}

const MAX = 6
const folders = computed(() => {
  const map = new Map<string, typeof PHOTOS>()
  for (const p of PHOTOS) {
    const path = order.value.map((k) => p[k]).join('/') || 'DCIM'
    map.set(path, [...(map.get(path) ?? []), p])
  }
  return [...map].map(([path, photos]) => ({ path, parts: path.split('/'), photos }))
})
const rest = computed(() => Math.max(0, folders.value.length - MAX))
</script>

<template>
  <div class="demo">
    <p class="demo-lead" id="demo-lead">
      {{ props.en ? 'Pick the levels, in order' : '階層を、好きな順に選んでみてください' }}
    </p>
    <div class="chips" role="group" aria-labelledby="demo-lead">
      <button
        v-for="f in FIELDS" :key="f.key" type="button" class="chip"
        :aria-pressed="order.includes(f.key)" @click="toggle(f.key)"
      >
        <span class="chip-no" aria-hidden="true">{{ order.includes(f.key) ? order.indexOf(f.key) + 1 : '+' }}</span>
        {{ props.en ? f.en : f.ja }}
      </button>
    </div>

    <TransitionGroup tag="ul" name="fold" class="folders" aria-live="polite">
      <li v-for="f in folders.slice(0, MAX)" :key="f.path" class="folder">
        <div class="prints" aria-hidden="true">
          <svg v-for="p in f.photos.slice(0, 3)" :key="p.id" viewBox="0 0 60 44">
            <rect width="60" height="44" fill="#fff" />
            <rect x="3" y="3" width="54" height="38" :fill="p.scene[0]" />
            <circle cx="41" cy="14" r="5" :fill="p.scene[1]" />
            <path d="M3 30C14 16 22 18 30 26S48 20 57 24V41H3Z" :fill="p.scene[2]" />
            <path d="M3 36C18 26 34 34 57 31V41H3Z" :fill="p.scene[3]" />
          </svg>
        </div>
        <div class="front">
          <span class="path"><span v-for="(part, i) in f.parts" :key="i">{{ part }}</span></span>
          <span class="count">{{ f.photos.length }}{{ props.en ? ' files' : ' 件' }}</span>
        </div>
      </li>
    </TransitionGroup>
    <p class="demo-note">
      <template v-if="rest">{{ props.en ? `and ${rest} more folders. ` : `ほか ${rest} フォルダ。` }}</template>
      {{ props.en ? 'Sample data: 18 files from three cameras.' : '見本のデータです（カメラ 3 台、18 件）。' }}
    </p>
  </div>
</template>
