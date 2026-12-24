<script setup lang="ts">
// スクリーンショットの枠。クリック / タップで拡大表示する。
import { computed, onMounted, ref } from 'vue'
import { useData } from 'vitepress'

// 画面が狭いときは、文字が読めるように要所だけを切り抜いた画像（shots/phone/）を出す。拡大表示は全体の画像。
// whole を付けると、狭いときも全体を出す
const props = defineProps<{ src: string; alt: string; whole?: boolean }>()
const phoneSrc = computed(() => props.src.replace('/shots/', '/shots/phone/'))

const { lang } = useData()
const closeLabel = computed(() => (lang.value.startsWith('en') ? 'Close' : '閉じる'))

const dialog = ref<HTMLDialogElement | null>(null)
const loaded = ref(false)
const thumb = ref<HTMLImageElement | null>(null)

// 画像がキャッシュにあると、Vue の起動より先に読み込みが終わり load イベントを拾えない
onMounted(() => {
  if (thumb.value?.complete && thumb.value.naturalWidth > 0) loaded.value = true
})

function open() {
  if (!loaded.value) return
  dialog.value?.showModal()
  // 画面が狭いときは画像が横にはみ出すので、中央から見えるようにする
  const el = dialog.value
  if (el) el.scrollLeft = Math.max(0, (el.scrollWidth - el.clientWidth) / 2)
}

function onBackdrop(ev: MouseEvent) {
  if (ev.target === dialog.value) dialog.value?.close()
}
</script>

<template>
  <figure
    class="shot"
    :class="{ empty: !loaded }"
    :role="loaded ? 'button' : undefined"
    :tabindex="loaded ? 0 : undefined"
    @click="open"
    @keydown.enter.prevent="open"
    @keydown.space.prevent="open"
  >
    <picture>
      <source v-if="!whole" media="(max-width: 600px)" :srcset="phoneSrc" />
      <img ref="thumb" :src="src" :alt="alt" @load="loaded = true" @error="loaded = false" />
    </picture>
    <div v-if="!loaded" class="ph" aria-hidden="true">
      <div class="ph-file">{{ src }}</div>
    </div>
  </figure>

  <dialog ref="dialog" class="lightbox" @click="onBackdrop">
    <button
      type="button"
      class="lightbox-close"
      :aria-label="closeLabel"
      @click="dialog?.close()"
    >
      &times;
    </button>
    <img :src="src" :alt="alt" />
  </dialog>
</template>
