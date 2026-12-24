<script setup lang="ts">
// アプリの階層チップ。Mac 版と Windows 版の見た目の差は style.css（html[data-os]）で付ける。
defineProps<{ icon: string; name: string; position?: number; action?: string }>()
defineEmits<{ act: [e: MouseEvent]; step: [by: -1 | 1] }>()

const ICONS: Record<string, string> = {
  maker: 'M3 14V2h7v12M10 6h3v8M1.500 14h13M5.200 5h2.600M5.200 7.700h2.600M5.200 10.400h2.600',
  model: 'M1.500 5h3l1.300-2h4.400l1.300 2h3v8.500h-13zM8 6.500a2.500 2.500 0 1 0 0 5a2.500 2.500 0 1 0 0-5',
  date: 'M2 3.500h12v10.500H2zM2 6.500h12M5 2v2M11 2v2M5 9h1.500M9.500 9H11M5 11.500h1.500',
  year: 'M2 3.500h12v10.500H2zM2 6.500h12M5 2v2M11 2v2M6 8.500l2 2l2-2M8 10.500V12.500',
  pair: 'M1.500 3h4v10h-4zM6 3h4v10H6zM10.500 3h4v10h-4z',
}
</script>

<template>
  <span class="chip-no" v-if="position">{{ position }}</span>
  <svg class="chip-icon" viewBox="0 0 16 16" aria-hidden="true"><path :d="ICONS[icon]" /></svg>
  <span>{{ name }}</span>
  <button
    type="button" class="chip-act" :aria-label="action" :tabindex="action ? undefined : -1"
    @click.stop="$emit('act', $event)"
    @keydown.left.prevent="$emit('step', -1)" @keydown.right.prevent="$emit('step', 1)"
  >
    <svg viewBox="0 0 16 16" aria-hidden="true"><path :d="position ? 'M4.500 4.500l7 7M11.500 4.500l-7 7' : 'M8 3.500v9M3.500 8h9'" /></svg>
  </button>
</template>
