<script setup lang="ts">
// 最上部。アプリの階層バーをそのまま触れるようにしたデモ。
// 階層を変えると、見出しのパスと、下の「整理前 → 整理後」が一緒に変わる。
//
// 見た目と動きは、見ている人の OS の版に合わせる（html[data-os]。config.mts の head で決める）。
// - Mac 版: 重なった瞬間にチップがよける。候補もその場で入る（HierarchyBarView.swift）
// - Windows 版: 並べ替えは重なるとよける。候補は落としたときに入る（HierarchyBar.xaml.cs）
//
// スマホの幅では、ウィンドウの飾りを外し、チップのすぐ下に結果を置く。操作はタップが主（ドラッグもできる）。
// 出し分けは style.css（.pc と .sp）
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import FieldChip from './FieldChip.vue'
import Print from './Print.vue'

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
      try: 'Try it yourself', hint: 'Grab and drag', applied: 'Applied hierarchy', pool: 'Candidate fields',
      tap: 'Tap to add', appliedSp: 'Folder order', poolSp: 'More fields',
      empty: 'Drop fields here', before: 'Before', beforeNote: '8 files mixed together in one folder', after: 'After', none: 'No folders', add: (n: string) => `Add ${n}`,
      remove: (n: string) => `Remove ${n}`, keys: 'Use the left and right arrow keys to reorder.',
    }
  : {
      try: '試してみる', hint: 'ドラッグで並べ替え', applied: '適用する階層', pool: '候補フィールド',
      tap: 'タップで追加', appliedSp: 'フォルダの階層', poolSp: '追加できる項目',
      empty: 'ここにフィールドをドロップ', before: '整理前', beforeNote: 'DCIM フォルダに 8 ファイル', after: '整理後', none: 'フォルダ分けなし', add: (n: string) => `${n}を追加`,
      remove: (n: string) => `${n}を外す`, keys: '左右の矢印キーで並べ替えられます。',
    })

const field = (k: Key) => FIELDS.find((f) => f.key === k)!
const name = (k: Key) => field(k)[props.en ? 'en' : 'ja']

// 見本の写真。値は EXIF に入っている形のまま。フォルダ名では空白が _ になる（アプリと同じ）
const SONY = { maker: 'SONY', model: 'ILCE-7M4' }
const FUJI = { maker: 'FUJIFILM', model: 'X-T5' }
const NIKON = { maker: 'NIKON CORPORATION', model: 'NIKON Z 8' }
// 空・太陽・遠い山・手前の山。同じ写真の JPG と RAW は同じ絵にする
const A = ['#ffb38a', '#fff3d6', '#c8553d', '#5b2333']
const B = ['#9fd8f5', '#ffffff', '#3f8fb5', '#174a63']
const C = ['#cfe3c0', '#fffbe6', '#6f9a58', '#2f5130']
const D = ['#f3a6b8', '#fff0ea', '#a34b78', '#4c2050']
const E = ['#31456e', '#f7e7b4', '#1f2d50', '#0d152b']
const FILES = [
  { stem: 'DSC04201', ext: 'JPG', ...SONY, date: '20260711', scene: A },
  { stem: 'DSC04201', ext: 'ARW', ...SONY, date: '20260711', scene: A },
  { stem: 'DSC04202', ext: 'JPG', ...SONY, date: '20260712', scene: B },
  { stem: 'DSCF1080', ext: 'JPG', ...FUJI, date: '20260712', scene: C },
  { stem: 'DSCF1080', ext: 'RAF', ...FUJI, date: '20260712', scene: C },
  { stem: 'DSCF1081', ext: 'JPG', ...FUJI, date: '20251103', scene: D },
  { stem: 'DSC_0315', ext: 'JPG', ...NIKON, date: '20251103', scene: E },
  { stem: 'DSC_0315', ext: 'NEF', ...NIKON, date: '20251103', scene: E },
].map((f) => ({ ...f, id: `${f.stem}.${f.ext}` }))
type Photo = (typeof FILES)[number]
function folderName(f: Photo, k: Key) {
  if (k === 'year') return f.date.slice(0, 4)
  if (k === 'pair') return f.ext === 'JPG' ? 'jpg' : 'raw'
  return f[k].replaceAll(' ', '_')
}

const order = ref<Key[]>(['maker', 'date'])
const pool = computed(() => FIELDS.map((f) => f.key).filter((k) => !order.value.includes(k)))

const path = computed(() =>
  order.value.length ? order.value.map((k) => field(k)[props.en ? 'pathEn' : 'pathJa']) : ['DCIM'])
// パスが長くなっても 1 行に収めるための、おおよその幅（em）
const width = computed(() =>
  [...path.value.join('/') + '/'].reduce((n, c) => n + (c === '/' ? 0.42 : c < '\u0080' ? 0.6 : 1), 0))

// 整理後のツリー。一番上のフォルダごとにまとめ、中は深さ付きの行で持つ
type Row = { id: string; depth: number; dir?: string; file?: Photo }
function rows(files: Photo[], depth: number, parent: string): Row[] {
  if (depth === order.value.length) return files.map((f) => ({ id: f.id, depth, file: f }))
  const map = new Map<string, Photo[]>()
  for (const f of files) {
    const name = folderName(f, order.value[depth])
    map.set(name, [...(map.get(name) ?? []), f])
  }
  return [...map].flatMap(([dir, inside]) => {
    const id = `${parent}/${dir}`
    return [{ id, depth, dir }, ...rows(inside, depth + 1, id)]
  })
}
const cards = computed(() => {
  if (!order.value.length) return [[{ id: 'DCIM', depth: 0, dir: 'DCIM' }, ...FILES.map((f) => ({ id: f.id, depth: 1, file: f }))] as Row[]]
  const out: Row[][] = []
  for (const r of rows(FILES, 0, '')) r.depth ? out.at(-1)!.push(r) : out.push([r])
  return out
})
const used = (k: Key) => order.value.includes(k)

// --- ファイルの動き。並びが変わると、前の場所から新しいフォルダへ移る ---
const flow = ref<HTMLElement | null>(null)
const waiting = ref(false) // 最初に飛び込んでくるまで、整理後のファイルを隠しておく
const phone = () => matchMedia('(max-width: 600px)').matches
const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches
const fileEls = () => [...(flow.value?.querySelectorAll<HTMLElement>('[data-file]') ?? [])]
function fly(from: Map<string, DOMRect>, duration: number, stagger: number) {
  fileEls().forEach((el, i) => {
    el.getAnimations().forEach((a) => a.cancel())
    const old = from.get(el.dataset.file!)
    if (!old) return
    const now = el.getBoundingClientRect()
    const [x, y] = [old.left - now.left, old.top - now.top]
    if (x || y) el.animate([{ transform: `translate(${x}px, ${y}px)` }, { transform: 'none' }], { duration, delay: i * stagger, fill: 'backwards', easing: 'cubic-bezier(0.3, 0.8, 0.3, 1)' })
  })
}
watch(order, () => {
  if (waiting.value || still()) return
  const from = new Map(fileEls().map((el) => [el.dataset.file!, el.getBoundingClientRect()]))
  nextTick(() => fly(from, 500, 0))
})
async function pourIn() {
  const from = new Map([...flow.value!.querySelectorAll<HTMLElement>('[data-src]')].map((el) => [el.dataset.src!, el.getBoundingClientRect()]))
  waiting.value = false
  await nextTick()
  fly(from, 800, 80)
}

// 見る人の OS。User-Agent で決まる（config.mts の head）
const os = ref<OS>('win')

// --- 編集 ---
function insert(key: Key, at: number) {
  const next = order.value.filter((k) => k !== key)
  next.splice(at, 0, key)
  if (next.join() !== order.value.join()) order.value = next
}
const remove = (key: Key) => { order.value = order.value.filter((k) => k !== key) }

function act(key: Key, e?: MouseEvent) {
  touched.value = true
  stopTour()
  if (order.value.includes(key)) remove(key)
  else insert(key, order.value.length)
  // キーボードで押したときは、移った先の同じチップへフォーカスを戻す
  if (e?.detail === 0) refocus(key)
}
function step(key: Key, by: -1 | 1) {
  const i = order.value.indexOf(key)
  if (i < 0) return
  touched.value = true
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
const touched = ref(false) // 触ったら、つかんで動かす案内を消す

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
    touched.value = true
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
const tapping = ref<Key | null>(null) // スマホの実演で、押しているように見せるチップ
let seen: IntersectionObserver | undefined
let pour: IntersectionObserver | undefined
function stopTour() {
  tour++
  seen?.disconnect()
  tapping.value = null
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
  await wait(2400) // 先に、ファイルが整理前から整理後へ飛び込む
  if (id !== tour) return
  if (phone()) {
    const tap = async (key: Key, done: () => void) => {
      tapping.value = key
      await wait(700)
      if (id !== tour) return false
      tapping.value = null
      done()
      await wait(1700)
      return id === tour
    }
    if (await tap('model', () => insert('model', order.value.length))) await tap('maker', () => remove('maker'))
    return
  }
  if (!(await carry('date', () => [applied().left + 34, applied().top + 24]))) return
  await carry('model', () => [applied().right - 24, applied().top + 24])
}

onMounted(() => {
  os.value = document.documentElement.dataset.os === 'mac' ? 'mac' : 'win'
  if (still()) return
  waiting.value = true
  pour = new IntersectionObserver(([e]) => {
    if (!e.isIntersecting) return
    pour!.disconnect()
    setTimeout(pourIn, 500)
  }, { threshold: 0.25 })
  pour.observe(flow.value!)
  seen = new IntersectionObserver(([e]) => {
    if (!e.isIntersecting) return
    seen!.disconnect()
    runTour()
  }, { threshold: phone() ? 0.3 : 0.9 })
  // スマホでは、結果のツリーが見えてから始める
  seen.observe(phone() ? flow.value! : win.value!)
})
onBeforeUnmount(() => { stopTour(); pour?.disconnect() })
</script>

<template>
  <section class="hero">
    <div class="in">
      <h1>
        {{ props.en ? 'File your photos under' : '写真を' }}
        <span class="path"><span :style="{ '--w': width }"><template v-for="p in path" :key="p">{{ p }}<i>/</i></template></span></span>
        <template v-if="!props.en">に振り分ける</template>
      </h1>
      <div class="hero-row">
        <div class="lead"><slot /></div>
        <div class="demo">
          <p class="try" id="try">{{ T.try }}</p>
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
            <p class="box-title"><span class="pc">{{ T.applied }}</span><span class="sp">{{ T.appliedSp }}</span></p>
            <TransitionGroup tag="ul" name="chip" class="box" data-zone="applied" :class="{ over: drag.key && drag.zone === 'applied' }">
              <li
                v-for="(k, i) in order" :key="k" class="chip on" :data-key="k" :class="{ held: drag.key === k, tapping: tapping === k }"
                @pointerdown="down($event, k)" @click="phone() && act(k)"
              >
                <FieldChip :icon="k" :name="name(k)" :position="i + 1" :action="`${T.remove(name(k))}. ${T.keys}`" @act="act(k, $event)" @step="step(k, $event)" />
              </li>
              <li v-if="!touched" key="hint" class="hint pc" aria-hidden="true">
                <svg viewBox="0 0 24 24"><path d="M9 12V4.500a1.500 1.500 0 0 1 3 0V10l5.500 1.200a2 2 0 0 1 1.500 2.200L18 18a3 3 0 0 1-3 2.500h-3.500a3 3 0 0 1-2.300-1.100L5 14.500a1.500 1.500 0 0 1 2.200-2z" /></svg>{{ T.hint }}
              </li>
              <li v-if="!order.length" key="empty" class="empty">{{ T.empty }}</li>
            </TransitionGroup>
            <p class="box-title">
              <span class="pc">{{ T.pool }}</span><span class="sp">{{ T.poolSp }}</span>
              <span v-if="!touched" class="hint tap sp" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M9 12V4.500a1.500 1.500 0 0 1 3 0V10l5.500 1.200a2 2 0 0 1 1.500 2.200L18 18a3 3 0 0 1-3 2.500h-3.500a3 3 0 0 1-2.300-1.100L5 14.500a1.500 1.500 0 0 1 2.200-2z" /></svg>{{ T.tap }}</span>
            </p>
            <TransitionGroup tag="ul" name="chip" class="box" data-zone="pool" :class="{ over: drag.key && drag.zone === 'pool' && order.includes(drag.key) }">
              <li
                v-for="k in pool" :key="k" class="chip" :data-key="k" :class="{ held: drag.key === k, tapping: tapping === k }"
                @pointerdown="down($event, k)" @click="act(k)"
              >
                <FieldChip :icon="k" :name="name(k)" :action="T.add(name(k))" @act="act(k, $event)" />
              </li>
            </TransitionGroup>
          </div>
        </div>
      </div>
    </div>

    <div ref="flow" class="flow" :class="{ waiting }">
      <div class="before">
        <p class="flow-title"><strong>{{ T.before }}</strong> {{ T.beforeNote }}</p>
        <ul>
          <li v-for="f in FILES" :key="f.id">
            <Print :scene="f.scene" :data-src="f.id" />
            <b>{{ f.stem }}<span :class="{ used: used('pair') }">.{{ f.ext }}</span></b>
            <span class="exif">
              <span :class="{ used: used('maker') }">{{ f.maker }}</span>
              <span :class="{ used: used('model') }">{{ f.model }}</span>
              <span :class="{ used: used('date') }"><span :class="{ used: used('year') }">{{ f.date.slice(0, 4) }}</span>/{{ f.date.slice(4, 6) }}/{{ f.date.slice(6) }}</span>
            </span>
          </li>
        </ul>
      </div>
      <svg class="flow-arrow" viewBox="0 0 48 48" aria-hidden="true"><path d="M2 18h24V6l20 18-20 18V30H2z" /></svg>
      <div class="after">
        <p class="flow-title" role="status"><strong>{{ T.after }}</strong> {{ order.map(name).join(' ＞ ') || T.none }}</p>
        <ul class="folders">
          <li v-for="card in cards" :key="card[0].id">
            <div v-for="r in card" :key="r.id" class="row" :class="{ dir: r.dir }">
              <i v-for="n in r.depth" :key="n" class="guide" />
              <template v-if="r.dir"><svg class="dir-icon" viewBox="0 0 20 16" aria-hidden="true"><path d="M1 14.500V1.500h6.500l2 2.500H19v10.500z" /></svg>{{ r.dir }}</template>
              <span v-else class="file" :data-file="r.id"><Print :scene="r.file!.scene" />{{ r.id }}</span>
            </div>
          </li>
        </ul>
      </div>
    </div>

    <div v-if="drag.key" class="ghost win-vars" aria-hidden="true" :style="{ transform: `translate(${drag.x - drag.dx}px, ${drag.y - drag.dy}px)` }">
      <div class="chip" :class="{ on: order.includes(drag.key) }">
        <FieldChip :icon="drag.key" :name="name(drag.key)" :position="order.includes(drag.key) ? order.indexOf(drag.key) + 1 : undefined" />
      </div>
      <span v-if="caption" class="ghost-caption">{{ caption }}</span>
      <svg v-if="drag.auto" class="ghost-cursor" viewBox="0 0 16 22" :style="{ left: `${drag.dx}px`, top: `${drag.dy}px` }"><path d="M1 1v16l4-3.500 2.600 6 2.800-1.200L7.800 12.500H13z" /></svg>
    </div>
  </section>
</template>
