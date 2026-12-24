import DefaultTheme from 'vitepress/theme'
import type { Theme } from 'vitepress'
import Landing from './components/Landing.vue'
// 見出しの書体。サイトと一緒に配信し、外部のフォントサービスは使わない
import '@fontsource/noto-sans-jp/800.css'
import './style.css'

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    // markdown から <Landing /> をそのまま書けるようにする
    app.component('Landing', Landing)
  },
} satisfies Theme
