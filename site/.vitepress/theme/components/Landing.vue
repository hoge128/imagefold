<script setup lang="ts">
// トップページ。最上部（FoldDemo）だけを派手にし、ほかは静かにまとめる。日本語版と英語版で同じ構成を使い、文言だけを切り替える。
import { computed } from 'vue'
import { useData } from 'vitepress'
import FoldDemo from './FoldDemo.vue'
import Shot from './Shot.vue'
import StoreBadges from './StoreBadges.vue'
import { CONTACT_EMAIL, MS_STORE_LIVE } from '../../constants'

const { lang } = useData()
const l = computed(() => (lang.value.startsWith('en') ? 'en' : 'ja') as 'ja' | 'en')

const TEXT = {
  ja: {
    lead: 'カメラで撮った写真を、EXIF の撮影日や機種ごとにフォルダ分けするアプリです。Mac と Windows で、無料で使えます。',
    both: 'Mac と Windows に対応',
    mac: 'macOS 26 以降',
    macNote: 'Mac App Store では、まだ旧名の「imanage」で公開しています。',
    macAlt: 'Mac 版のメイン画面',
    win: 'Windows 10（1809 以降）/ 11、x64',
    winSoon: '近日配信予定です。',
    winAlt: 'Windows 版のメイン画面',
    steps: [
      { h: '整理方法は自由自在', p: 'メーカー、機種、撮影日、レンズ、F値、評価など 24 種類の項目から、自由に選択可能。よく使う組み合わせはプリセットに登録。あなたのワークフローを高速化します。', img: 'step-order', alt: '候補の項目をすべて表示した画面' },
      { h: '移動候補も可視化', p: '整理ルールに基づいて、写真がどのフォルダへ移動するかを可視化。実行ボタンを押すまで、写真は動きません。', img: 'step-preview', alt: '振り分け先のフォルダのプレビュー' },
      { h: 'ワンタッチで元どおり', p: '直前の振り分けは、⌘Z（Windows は Ctrl+Z）で取り消し可能。何百枚動かした後でも、元の場所に戻せます。', img: 'step-undo', alt: '振り分けを取り消した画面' },
    ],
    care: '設計方針',
    points: [
      { h: 'タイムスタンプを変えない', p: '作成日時は、いつ撮った写真かを知る手がかりです。移動してもコピーしても、元の日時のまま残します。' },
      { h: '写真を失わない', p: 'ファイルを上書きせず、消すときは必ずゴミ箱に入れます。' },
      { h: '写真を外に送らない', p: '写真はプライバシーそのものです。クラウドにも開発者にも送りません。アプリはネットワークに接続しません。', link: 'プライバシーポリシー', href: '/privacy' },
    ],
    end: 'ダウンロード（無料）',
    contact: 'お問い合わせ',
    contactText: '使い方の質問、不具合の報告、ご要望はメールでお送りください。',
  },
  en: {
    lead: 'Imagefold sorts camera photos by their EXIF: capture date, camera, lens, rating and more. A free app for Mac and Windows.',
    both: 'The same on Mac and Windows',
    mac: 'macOS 26 or later',
    macNote: 'Listed on the Mac App Store under its former name, “imanage”.',
    macAlt: 'The main window on macOS',
    win: 'Windows 10 (1809 or later) and 11, x64',
    winSoon: 'Coming soon.',
    winAlt: 'The main window on Windows',
    steps: [
      { h: 'Organize it your way', p: 'Choose freely from 24 fields, including maker, model, date, lens, F-number and rating. Save the combinations you use often as presets and speed up your workflow.', img: 'step-order', alt: 'The window with every available field shown' },
      { h: 'See where everything goes', p: 'Imagefold shows which folder each photo will move to under your rules. Nothing moves until you press the button.', img: 'step-preview', alt: 'A preview of the resulting folders' },
      { h: 'Back in one keystroke', p: 'Undo your last run with ⌘Z, or Ctrl+Z on Windows. Even hundreds of photos go back to where they were.', img: 'step-undo', alt: 'The window after an undo' },
    ],
    care: 'Design principles',
    points: [
      { h: 'Timestamps stay the same', p: 'The creation date helps tell you when a photo was taken. Moved or copied, every file keeps its original date.' },
      { h: 'No photo gets lost', p: 'Files are never overwritten, and anything deleted goes to the Trash or Recycle Bin.' },
      { h: 'Your photos stay with you', p: 'Photos are private. They are never sent to a cloud service or to us, and the app never connects to the network.', link: 'Privacy policy', href: '/en/privacy' },
    ],
    end: 'Imagefold is free',
    contact: 'Contact',
    contactText: 'Questions, bug reports and requests are welcome by email.',
  },
} as const
const t = computed(() => TEXT[l.value])
</script>

<template>
  <div class="land">
    <FoldDemo :en="l === 'en'">
      <p>{{ t.lead }}</p>
      <StoreBadges :lang="l" />
    </FoldDemo>

    <section class="in part">
      <h2>{{ t.both }}</h2>
      <div class="two">
        <div>
          <Shot :src="`/shots/win-1-${l}.webp`" :alt="t.winAlt" whole />
          <h3>Windows</h3>
          <p>{{ t.win }}<template v-if="!MS_STORE_LIVE"><br />{{ t.winSoon }}</template></p>
        </div>
        <div>
          <Shot :src="`/shots/hero-${l}.webp`" :alt="t.macAlt" whole />
          <h3>Mac</h3>
          <p>{{ t.mac }}<br />{{ t.macNote }}</p>
        </div>
      </div>
    </section>

    <section id="features" class="in part steps">
      <div v-for="s in t.steps" :key="s.h" class="step">
        <div><h2>{{ s.h }}</h2><p>{{ s.p }}</p></div>
        <Shot :src="`/shots/${s.img}-${l}.webp`" :alt="s.alt" />
      </div>
    </section>

    <section class="in part care">
      <h2>{{ t.care }}</h2>
      <dl>
        <div v-for="p in t.points" :key="p.h"><dt>{{ p.h }}</dt><dd>{{ p.p }}<template v-if="p.link"><br /><a :href="p.href">{{ p.link }}</a></template></dd></div>
      </dl>
    </section>

    <section class="end">
      <div class="in"><h2>{{ t.end }}</h2><StoreBadges :lang="l" /></div>
    </section>

    <section id="contact" class="in part care contact">
      <h2>{{ t.contact }}</h2>
      <p>{{ t.contactText }}<br /><a :href="`mailto:${CONTACT_EMAIL}`">{{ CONTACT_EMAIL }}</a></p>
    </section>
  </div>
</template>
