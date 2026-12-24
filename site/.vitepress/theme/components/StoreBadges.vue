<script setup lang="ts">
// 公式バッジは加工・変形が禁止されているため、拡大縮小と余白だけで扱う。
import { APP_STORE_URL, MS_STORE_BADGE, MS_STORE_URL } from '../../constants'

defineProps<{ lang: 'ja' | 'en' }>()
const ALT = {
  ja: ['Mac App Store からダウンロード', 'Microsoft Store からダウンロード'],
  en: ['Download on the Mac App Store', 'Download from the Microsoft Store'],
}
</script>

<template>
  <div class="stores">
    <a :href="APP_STORE_URL[lang]" target="_blank" rel="noopener"><img :src="`/badges/mac-app-store-${lang}.svg`" :alt="ALT[lang][0]" height="48" /></a>
    <a :href="MS_STORE_URL[lang]" target="_blank" rel="noopener"><img :src="MS_STORE_BADGE[lang]" :alt="ALT[lang][1]" height="48" /></a>
  </div>
</template>
