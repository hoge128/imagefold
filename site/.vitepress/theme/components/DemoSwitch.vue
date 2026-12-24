<script setup lang="ts">
// 開発中だけの部品。デモを Mac 版・Windows 版の見た目に手で切り替える。本番では User-Agent で決まる
defineProps<{ os: 'mac' | 'win' }>()
defineEmits<{ pick: [os: 'mac' | 'win'] }>()
</script>

<template>
  <div class="look" role="group" aria-label="デモの見た目（開発中だけ表示）">
    <button type="button" :aria-pressed="os === 'mac'" @click="$emit('pick', 'mac')">Mac</button>
    <button type="button" :aria-pressed="os === 'win'" @click="$emit('pick', 'win')">Windows</button>
  </div>
</template>

<style scoped>
.look { display: inline-flex; margin-top: 10px; border: 2px solid currentColor; border-radius: 3px; }
button { min-height: 36px; padding: 0 16px; font-size: 14px; font-weight: 700; color: inherit; }
button[aria-pressed="true"] { background: var(--hero-ink); color: var(--hero); }
button:focus-visible { outline: 3px solid #1c46e8; outline-offset: 3px; }
</style>
