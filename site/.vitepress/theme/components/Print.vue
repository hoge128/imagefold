<script setup lang="ts">
// 見本の写真。実写は使わず、色違いの風景を描く
defineProps<{ scene: string[] }>()
</script>

<template>
  <svg class="print" viewBox="0 0 60 44" aria-hidden="true">
    <rect width="60" height="44" fill="#fff" />
    <rect x="2.500" y="2.500" width="55" height="39" :fill="scene[0]" />
    <circle cx="41" cy="13" r="5" :fill="scene[1]" />
    <path d="M2.500 27C14 13 22 15 30 23S48 17 57.500 21V41.500H2.500Z" :fill="scene[2]" />
    <path d="M2.500 34C18 24 34 32 57.500 28V41.500H2.500Z" :fill="scene[3]" />
  </svg>
</template>
