import DefaultTheme from 'vitepress/theme'
import type { Theme } from 'vitepress'
import Landing from './components/Landing.vue'
import './style.css'

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    // markdown から <Landing /> をそのまま書けるようにする
    app.component('Landing', Landing)
  },
} satisfies Theme
