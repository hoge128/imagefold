<script setup lang="ts">
// 公式バッジは加工・変形が禁止されているため、拡大縮小と余白だけで扱う。
// 配信前の Microsoft Store も、公式バッジを灰色に加工せず、自前の表示にする。
import { APP_STORE_URL, MS_STORE_BADGE, MS_STORE_LIVE, MS_STORE_URL } from '../../constants'

defineProps<{ lang: 'ja' | 'en' }>()
const T = {
  ja: { mac: 'Mac App Store からダウンロード', win: 'Microsoft Store からダウンロード', soon: '近日配信予定' },
  en: { mac: 'Download on the Mac App Store', win: 'Download from the Microsoft Store', soon: 'Coming soon' },
}
</script>

<template>
  <div class="stores">
    <a :href="APP_STORE_URL[lang]" target="_blank" rel="noopener"><img :src="`/badges/mac-app-store-${lang}.svg`" :alt="T[lang].mac" height="48" /></a>
    <a v-if="MS_STORE_LIVE" :href="MS_STORE_URL[lang]" target="_blank" rel="noopener"><img :src="MS_STORE_BADGE[lang]" :alt="T[lang].win" height="48" /></a>
    <span v-else class="soon">
      <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 8h16v12H4zM8.500 8V6.500a3.500 3.500 0 0 1 7 0V8" /></svg>
      <span>Microsoft Store<small>{{ T[lang].soon }}</small></span>
    </span>
  </div>
</template>
