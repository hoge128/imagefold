<script setup lang="ts">
// トップページ。最上部（FoldDemo）だけを派手にし、ほかは静かにまとめる。日本語版と英語版で同じ構成を使い、文言だけを切り替える。
import { computed } from 'vue'
import { useData } from 'vitepress'
import FoldDemo from './FoldDemo.vue'
import Shot from './Shot.vue'
import StoreBadges from './StoreBadges.vue'
import { MS_STORE_LIVE } from '../../constants'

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
      { h: 'フォルダの分け方を決める', p: 'メーカー、機種、撮影日、レンズ、F値、評価など 24 種類の項目から、使うものを選んでドラッグで並べます。よく使う組み合わせはプリセットに保存できます。', img: 'step-order', alt: '候補の項目をすべて表示した画面' },
      { h: '移動先を確認する', p: '写真をドロップすると、移動先のフォルダとファイルが一覧で表示されます。この時点ではまだ何も移動していません。問題がなければ実行ボタンを押します。', img: 'step-preview', alt: '振り分け先のフォルダのプレビュー' },
      { h: '元に戻す', p: '直前の振り分けは、⌘Z（Windows は Ctrl+Z）で取り消せます。ファイルは元の場所に戻ります。', img: 'step-undo', alt: '振り分けを取り消した画面' },
    ],
    care: 'ファイルの扱いについて',
    points: [
      ['作成日時', '移動しても、ファイルの作成日時は変わりません。'],
      ['RAW と XMP', 'JPG と同じ名前の RAW ファイルや XMP ファイルも、一緒に移動します。'],
      ['星評価', 'XMP ファイルの評価と、画像に埋め込まれた評価の両方を読み込みます。'],
      ['削除', 'コピーを取り消したときなど、ファイルを消す場合はゴミ箱に入れます。'],
    ],
    privacy: 'プライバシー',
    privacyText: '写真や個人情報を外部に送信することはありません。アプリはネットワークに接続しません。',
    end: 'ダウンロード（無料）',
    privacyLink: 'プライバシーポリシー',
    privacyHref: '/privacy',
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
      { h: 'Set the order', p: 'Drag 24 fields, including maker, model, date, lens, F-number and rating, into any order. Save the ones you use often as presets.', img: 'step-order', alt: 'The window with every available field shown' },
      { h: 'See it before it moves', p: 'Drop your photos in and the resulting folders appear first. Not a single photo moves until you say so.', img: 'step-preview', alt: 'A preview of the resulting folders' },
      { h: 'Put it all back', p: 'Undo your last run with ⌘Z, or Ctrl+Z on Windows. The files go back to where they were.', img: 'step-undo', alt: 'The window after an undo' },
    ],
    care: 'Your photos stay as they are',
    points: [
      ['Keeps the creation date', 'Each file still shows its original creation date after filing.'],
      ['Never leaves RAW behind', 'RAW files and XMP sidecars with the same name travel with the JPG.'],
      ['Reads star ratings', 'From XMP sidecars and embedded XMP alike.'],
      ['Never erases', 'Nothing is deleted outright. Deletions always go through the Trash or Recycle Bin.'],
    ],
    privacy: 'Sends nothing',
    privacyText: 'No personal data collected, no network communication, no analytics.',
    end: 'Imagefold is free',
    privacyLink: 'Read the privacy policy',
    privacyHref: '/en/privacy',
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
          <Shot :src="`/shots/win-1-${l}.webp`" :alt="t.winAlt" />
          <h3>Windows</h3>
          <p>{{ t.win }}<template v-if="!MS_STORE_LIVE"><br />{{ t.winSoon }}</template></p>
        </div>
        <div>
          <Shot :src="`/shots/hero-${l}.webp`" :alt="t.macAlt" />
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
        <div v-for="p in t.points" :key="p[0]"><dt>{{ p[0] }}</dt><dd>{{ p[1] }}</dd></div>
        <div><dt>{{ t.privacy }}</dt><dd>{{ t.privacyText }} <a :href="t.privacyHref">{{ t.privacyLink }}</a></dd></div>
      </dl>
    </section>

    <section class="end">
      <div class="in"><h2>{{ t.end }}</h2><StoreBadges :lang="l" /></div>
    </section>
  </div>
</template>
