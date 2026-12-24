<script setup lang="ts">
// 最上部。アプリの階層バーをそのまま触れるようにしたデモ。
// 階層を変えると、見出しのパスと下のフォルダが一緒に変わる。
//
// 見た目と動きは、見ている人の OS の版に合わせる（html[data-os]。config.mts の head で決める）。
// - Mac 版: 重なった瞬間にチップがよける。候補もその場で入る（HierarchyBarView.swift）
// - Windows 版: 並べ替えは重なるとよける。候補は落としたときに入る（HierarchyBar.xaml.cs）
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import FieldChip from './FieldChip.vue'

const props = defineProps<{ en: boolean }>()

type Key = 'maker' | 'model' | 'date' | 'year' | 'pair'
type OS = 'mac' | 'win'
// name はアプリのチップの表記、path は見出しに出す短い表記
const FIELDS: { key: Key; ja: string; en: string; pathJa: string; pathEn: string }[] = [
  { key: 'maker', ja: 'メーカー', en: 'Maker', pathJa: 'メーカー', pathEn: 'maker' },
  { key: 'model', ja: '機種', en: 'Model', pathJa: '機種', pathEn: 'model' },
  { key: 'date', ja: '撮影日', en: 'Date', pathJa: '撮影日', pathEn: 'date' },
  { key: 'year', ja: '撮影年(Y)', en: 'Year (Y)', pathJa: '撮影年', pathEn: 'year' },
  { key: 'pair', ja: 'Imagefold ペアリング', en: 'Imagefold pairing', pathJa: 'jpg・raw', pathEn: 'jpg-raw' },
]
const T = computed(() => props.en
  ? {
      try: 'Try it here.', how: 'Drag the chips to change the order.', applied: 'Applied hierarchy', pool: 'Candidate fields',
      empty: 'Drop fields here', look: 'Show the demo as', add: (n: string) => `Add ${n}`,
      remove: (n: string) => `Remove ${n}`, keys: 'Use the left and right arrow keys to reorder.',
    }
  : {
      try: 'ここで試せます。', how: 'チップをドラッグして、順番を変えてみてください。', applied: '適用する階層', pool: '候補フィールド',
      empty: 'ここにフィールドをドロップ', look: 'デモの見た目', add: (n: string) => `${n}を追加`,
      remove: (n: string) => `${n}を外す`, keys: '左右の矢印キーで並べ替えられます。',
    })

const field = (k: Key) => FIELDS.find((f) => f.key === k)!
const name = (k: Key) => field(k)[props.en ? 'en' : 'ja']

const CAMERAS = [
  { maker: 'SONY', model: 'ILCE-7M4', dates: ['20260711', '20260711', '20260712'] },
  { maker: 'FUJIFILM', model: 'X-T5', dates: ['20260712', '20260712', '20251103'] },
  { maker: 'NIKON_CORPORATION', model: 'NIKON_Z_8', dates: ['20251103', '20251103', '20251103'] },
]
// 空・太陽・遠い山・手前の山
const SCENES = [
  ['#ffb38a', '#fff3d6', '#c8553d', '#5b2333'],
  ['#9fd8f5', '#ffffff', '#3f8fb5', '#174a63'],
  ['#31456e', '#f7e7b4', '#1f2d50', '#0d152b'],
  ['#cfe3c0', '#fffbe6', '#6f9a58', '#2f5130'],
  ['#f3a6b8', '#fff0ea', '#a34b78', '#4c2050'],
]
const PHOTOS = CAMERAS.flatMap((c, i) =>
  c.dates.flatMap((date, j) =>
    ['jpg', 'raw'].map((pair) => ({
      id: `${i}${j}${pair}`, maker: c.maker, model: c.model, date, year: date.slice(0, 4), pair,
      scene: SCENES[(i * 3 + j) % SCENES.length],
    })),
  ),
)

const order = ref<Key[]>(['maker', 'date'])
const pool = computed(() => FIELDS.map((f) => f.key).filter((k) => !order.value.includes(k)))

const path = computed(() =>
  order.value.length ? order.value.map((k) => field(k)[props.en ? 'pathEn' : 'pathJa']) : ['DCIM'])
// パスが長くなっても 1 行に収めるための、おおよその幅（em）
const width = computed(() =>
  [...path.value.join('/') + '/'].reduce((n, c) => n + (c === '/' ? 0.42 : c < '\u0080' ? 0.6 : 1), 0))

const MAX = 6
const folders = computed(() => {
  const map = new Map<string, typeof PHOTOS>()
  for (const p of PHOTOS) {
    const key = order.value.map((k) => p[k]).join('/') || 'DCIM'
    map.set(key, [...(map.get(key) ?? []), p])
  }
  return [...map].map(([key, photos]) => ({ key, parts: key.split('/'), photos }))
})
const rest = computed(() => Math.max(0, folders.value.length - MAX))

// --- OS の見た目 ---
const os = ref<OS>('win')
function setOS(v: OS) {
  stopTour()
  os.value = v
  document.documentElement.dataset.os = v
}

// --- 編集 ---
function insert(key: Key, at: number) {
  const next = order.value.filter((k) => k !== key)
  next.splice(at, 0, key)
  if (next.join() !== order.value.join()) order.value = next
}
const remove = (key: Key) => { order.value = order.value.filter((k) => k !== key) }

function act(key: Key, e?: MouseEvent) {
  stopTour()
  if (order.value.includes(key)) remove(key)
  else insert(key, order.value.length)
  // キーボードで押したときは、移った先の同じチップへフォーカスを戻す
  if (e?.detail === 0) refocus(key)
}
function step(key: Key, by: -1 | 1) {
  const i = order.value.indexOf(key)
  if (i < 0) return
  stopTour()
  insert(key, Math.min(order.value.length - 1, Math.max(0, i + by)))
  refocus(key)
}
const chipEl = (key: Key) => win.value?.querySelector<HTMLElement>(`[data-key="${key}"]`)
const refocus = (key: Key) => nextTick(() => chipEl(key)?.querySelector('button')?.focus())

// --- ドラッグ（マウス・指・ペン共通） ---
const win = ref<HTMLElement | null>(null)
const drag = reactive({ key: null as Key | null, x: 0, y: 0, dx: 0, dy: 0, zone: '' as '' | 'applied' | 'pool', auto: false })
const caption = computed(() => {
  if (os.value !== 'win' || !drag.key) return ''
  const inOrder = order.value.includes(drag.key)
  if (drag.zone === 'applied' && !inOrder) return T.value.add(name(drag.key))
  if (drag.zone === 'pool' && inOrder) return T.value.remove(name(drag.key))
  return ''
})
let press: { key: Key; id: number; x: number; y: number } | null = null
let over: string | null = null
let suppressClick = false

const boxAt = (x: number, y: number) => {
  for (const zone of ['applied', 'pool'] as const) {
    const r = win.value!.querySelector(`[data-zone=${zone}]`)!.getBoundingClientRect()
    if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return zone
  }
  return ''
}
// 動いている途中の位置ではなく、落ち着く先の位置で当たりを見る。途中の位置だと行き来して震える
function chipAt(x: number, y: number) {
  const list = win.value!.querySelector<HTMLElement>('[data-zone=applied]')!
  const r = list.getBoundingClientRect()
  const [lx, ly] = [x - r.left, y - r.top]
  for (const el of list.querySelectorAll<HTMLElement>('.chip:not(.chip-leave-active)')) {
    if (lx >= el.offsetLeft && lx <= el.offsetLeft + el.offsetWidth && ly >= el.offsetTop && ly <= el.offsetTop + el.offsetHeight)
      return el.dataset.key as Key
  }
  return null
}

function lift(key: Key, x: number, y: number) {
  const r = chipEl(key)!.getBoundingClientRect()
  Object.assign(drag, { key, x, y, dx: x - r.left, dy: y - r.top, zone: boxAt(x, y) })
  over = key
}
function hover(x: number, y: number) {
  Object.assign(drag, { x, y, zone: boxAt(x, y) })
  const target = drag.zone === 'applied' ? chipAt(x, y) : null
  if (target === over) return
  over = target
  if (!target || target === drag.key) return
  const from = order.value.indexOf(drag.key!)
  if (from >= 0 || os.value === 'mac') insert(drag.key!, order.value.indexOf(target))
}
function drop() {
  const key = drag.key!
  const applied = order.value.includes(key)
  if (drag.zone === 'applied' && !applied) {
    let at = order.value.length
    if (os.value === 'win') {
      // 落とした所より前に中心があるチップの後ろへ入れる
      const list = win.value!.querySelector<HTMLElement>('[data-zone=applied]')!
      const r = list.getBoundingClientRect()
      at = [...list.querySelectorAll<HTMLElement>('.chip:not(.chip-leave-active)')].filter((el) => {
        const top = el.offsetTop + r.top
        return drag.y > top + el.offsetHeight || (drag.y >= top && drag.x > r.left + el.offsetLeft + el.offsetWidth / 2)
      }).length
    }
    insert(key, at)
  } else if (drag.zone === 'pool' && applied) remove(key)
  drag.key = null
}

function down(e: PointerEvent, key: Key) {
  if (e.button !== 0 || press) return
  stopTour()
  suppressClick = false
  press = { key, id: e.pointerId, x: e.clientX, y: e.clientY }
}
function move(e: PointerEvent) {
  if (!press || e.pointerId !== press.id) return
  if (!drag.key) {
    if (Math.hypot(e.clientX - press.x, e.clientY - press.y) < 5) return
    // チップは箱を移ると作り直されるので、消えない親で受け続ける
    win.value!.setPointerCapture(e.pointerId)
    lift(press.key, press.x, press.y)
  }
  hover(e.clientX, e.clientY)
}
function up(e: PointerEvent) {
  if (!press || e.pointerId !== press.id) return
  press = null
  if (!drag.key) return
  suppressClick = true
  if (e.type === 'pointercancel') drag.key = null
  else drop()
}
function clickCapture(e: MouseEvent) {
  if (suppressClick && e.detail !== 0) e.stopPropagation()
  suppressClick = false
}

// --- 最初に 1 度だけ、並べ替えをやって見せる。触られたらすぐ止める ---
let tour = 0
let seen: IntersectionObserver | undefined
function stopTour() {
  tour++
  seen?.disconnect()
  if (drag.auto) Object.assign(drag, { key: null, auto: false })
}
async function runTour() {
  const id = ++tour
  const wait = (ms: number) => new Promise((r) => setTimeout(r, ms))
  const center = (el: Element) => {
    const r = el.getBoundingClientRect()
    return [r.left + r.width / 2, r.top + r.height / 2]
  }
  // 行き先は毎コマ測り直す。途中でスクロールされてもずれない
  const carry = async (key: Key, to: () => number[]) => {
    const [sx, sy] = center(chipEl(key)!)
    drag.auto = true
    lift(key, sx, sy)
    await wait(350)
    const t0 = performance.now()
    for (let p = 0; p < 1;) {
      await new Promise(requestAnimationFrame)
      if (id !== tour) return false
      p = Math.min(1, (performance.now() - t0) / 900)
      const k = p < 0.5 ? 4 * p ** 3 : 1 - (-2 * p + 2) ** 3 / 2
      const [ex, ey] = to()
      hover(sx + (ex - sx) * k, sy + (ey - sy) * k - Math.sin(p * Math.PI) * 10)
    }
    await wait(300)
    if (id !== tour) return false
    drop()
    drag.auto = false
    await wait(900)
    return id === tour
  }
  const applied = () => win.value!.querySelector('[data-zone=applied]')!.getBoundingClientRect()
  await wait(900)
  if (id !== tour) return
  if (!(await carry('date', () => [applied().left + 34, applied().top + 24]))) return
  await carry('model', () => [applied().right - 24, applied().top + 24])
}

onMounted(() => {
  os.value = document.documentElement.dataset.os === 'mac' ? 'mac' : 'win'
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return
  seen = new IntersectionObserver(([e]) => {
    if (!e.isIntersecting) return
    seen!.disconnect()
    runTour()
  }, { threshold: 0.9 })
  seen.observe(win.value!)
})
onBeforeUnmount(stopTour)
</script>

<template>
  <section class="hero">
    <div class="in">
      <h1>
        {{ props.en ? 'File your photos under' : '写真を' }}
        <span class="path"><span :style="{ '--w': width }"><template v-for="p in path" :key="p">{{ p }}<i>/</i></template></span></span>
        <template v-if="!props.en">へ振り分ける。</template>
      </h1>
      <div class="hero-row">
        <div class="lead"><slot /></div>
        <div class="demo">
          <p class="try" id="try"><strong>{{ T.try }}</strong> {{ T.how }}</p>
          <div
            ref="win" class="win" role="group" aria-labelledby="try" :class="{ dragging: drag.key }"
            @pointermove="move" @pointerup="up" @pointercancel="up" @click.capture="clickCapture"
          >
            <div class="win-bar" aria-hidden="true">
              <span class="mac-dots"><i /><i /><i /></span>
              <img class="win-icon" src="/favicon.svg" alt="" width="16" height="16" />
              <span class="win-title">Imagefold</span>
              <svg class="win-caps" viewBox="0 0 90 10"><path d="M0 5h10M40 .500h9v9h-9zM80 0l10 10M90 0l-10 10" /></svg>
            </div>
            <p class="box-title">{{ T.applied }}</p>
            <TransitionGroup tag="ul" name="chip" class="box" data-zone="applied" :class="{ over: drag.key && drag.zone === 'applied' }">
              <li
                v-for="(k, i) in order" :key="k" class="chip on" :data-key="k" :class="{ held: drag.key === k }"
                @pointerdown="down($event, k)"
              >
                <FieldChip :icon="k" :name="name(k)" :position="i + 1" :action="`${T.remove(name(k))}. ${T.keys}`" @act="act(k, $event)" @step="step(k, $event)" />
              </li>
              <li v-if="!order.length" key="empty" class="empty">{{ T.empty }}</li>
            </TransitionGroup>
            <p class="box-title">{{ T.pool }}</p>
            <TransitionGroup tag="ul" name="chip" class="box" data-zone="pool" :class="{ over: drag.key && drag.zone === 'pool' && order.includes(drag.key) }">
              <li
                v-for="k in pool" :key="k" class="chip" :data-key="k" :class="{ held: drag.key === k }"
                @pointerdown="down($event, k)" @click="act(k)"
              >
                <FieldChip :icon="k" :name="name(k)" :action="T.add(name(k))" @act="act(k, $event)" />
              </li>
            </TransitionGroup>
          </div>
          <div class="under">
          <div class="look" role="group" :aria-label="T.look">
            <button type="button" :aria-pressed="os === 'mac'" @click="setOS('mac')">Mac</button>
            <button type="button" :aria-pressed="os === 'win'" @click="setOS('win')">Windows</button>
          </div>
          <p class="sample" role="status">
        {{ props.en ? 'Sample: 18 files from three cameras' : '見本: カメラ 3 台、18 件' }}<template v-if="rest">{{ props.en ? `. ${rest} more folders not shown` : `（ほかに ${rest} フォルダ）` }}</template>
      </p>
          </div>
        </div>
      </div>
    </div>

    <TransitionGroup tag="ul" name="fold" class="folders" :style="{ '--n': Math.min(MAX, folders.length) }">
      <li v-for="f in folders.slice(0, MAX)" :key="f.key">
        <div class="prints" aria-hidden="true">
          <svg v-for="p in f.photos.slice(0, 3)" :key="p.id" viewBox="0 0 60 44">
            <rect width="60" height="44" fill="#fff" />
            <rect x="2.5" y="2.5" width="55" height="39" :fill="p.scene[0]" />
            <circle cx="41" cy="13" r="5" :fill="p.scene[1]" />
            <path d="M2.5 27C14 13 22 15 30 23S48 17 57.5 21V41.500H2.500Z" :fill="p.scene[2]" />
            <path d="M2.500 34C18 24 34 32 57.500 28V41.500H2.500Z" :fill="p.scene[3]" />
          </svg>
        </div>
        <div class="front">
          <span v-for="(part, i) in f.parts" :key="i" :style="{ paddingInlineStart: `${i * 0.7}em` }"><template v-for="(w, j) in part.split(/(?<=_)/)" :key="j">{{ w }}<wbr /></template>/</span>
          <small>{{ f.photos.length }}{{ props.en ? ' files' : ' 件' }}</small>
        </div>
      </li>
    </TransitionGroup>

    <div v-if="drag.key" class="ghost win-vars" aria-hidden="true" :style="{ transform: `translate(${drag.x - drag.dx}px, ${drag.y - drag.dy}px)` }">
      <div class="chip" :class="{ on: order.includes(drag.key) }">
        <FieldChip :icon="drag.key" :name="name(drag.key)" :position="order.includes(drag.key) ? order.indexOf(drag.key) + 1 : undefined" />
      </div>
      <span v-if="caption" class="ghost-caption">{{ caption }}</span>
      <svg v-if="drag.auto" class="ghost-cursor" viewBox="0 0 16 22" :style="{ left: `${drag.dx}px`, top: `${drag.dy}px` }"><path d="M1 1v16l4-3.500 2.600 6 2.800-1.200L7.800 12.500H13z" /></svg>
    </div>
  </section>
</template>
