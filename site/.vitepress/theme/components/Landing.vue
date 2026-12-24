<script setup lang="ts">
// トップページ。日本語版と英語版で同じ構成を使い、文言だけを切り替える。
import { computed } from 'vue'
import { useData } from 'vitepress'
import { APP_STORE_URL, MS_STORE_BADGE, MS_STORE_URL } from '../../constants'
import FoldDemo from './FoldDemo.vue'
import Shot from './Shot.vue'

const { lang } = useData()
const l = computed(() => (lang.value.startsWith('en') ? 'en' : 'ja') as 'ja' | 'en')

const TEXT = {
  ja: {
    title: '写真を、思いどおりのフォルダへ。',
    lead: '撮影日・機種・レンズ・評価などの EXIF をもとに、カメラの写真を自動で振り分けます。Mac と Windows で使える、無料のアプリです。',
    macBadge: 'Mac App Store からダウンロード',
    winBadge: 'Microsoft Store から入手',
    both: 'Mac でも、Windows でも',
    bothText: '見た目はそれぞれの OS になじませ、できることはそろえました。',
    mac: 'macOS 26 以降',
    macNote: 'Mac App Store では、旧称「imanage」で配信しています。',
    macAlt: 'Mac 版のメイン画面',
    win: 'Windows 10（1809 以降）/ 11、x64',
    winNote: '必要なものはすべて同梱。ほかに入れるものはありません。',
    winAlt: 'Windows 版のメイン画面',
    steps: [
      { h: '並べて決める', p: 'メーカー・機種・撮影日・レンズ・F値・評価など、24 種類の項目をドラッグで好きな順に並べます。よく使う並びはプリセットに保存できます。', img: 'step-order', alt: '候補の項目をすべて表示した画面' },
      { h: '見てから動かす', p: '写真を放り込むと、振り分けたあとのフォルダが先に見えます。実行するまで、写真は 1 枚も動きません。', img: 'step-preview', alt: '振り分け先のフォルダのプレビュー' },
      { h: 'いつでも戻せる', p: '振り分けの記録が残るので、⌘Z か Ctrl+Z で元の場所へ戻せます。', img: 'step-undo', alt: '振り分けを取り消した画面' },
    ],
    care: '写真を、傷つけない。',
    points: [
      ['作成日時を変えない', 'ファイルの作成日時は、振り分けたあとも元のままです。'],
      ['RAW を取り残さない', '同じ名前の RAW と XMP サイドカーを、JPG と一緒に動かします。'],
      ['星評価を読む', 'XMP のサイドカーと埋め込みの、どちらの評価にも対応します。'],
      ['消さない', '完全な削除はしません。削除は必ずゴミ箱を通ります。'],
    ],
    privacy: '写真は、あなたのコンピューターから出ません。',
    privacyText: '個人情報の収集も、ネットワーク通信も、解析ツールの組み込みもありません。すべての処理が手元で終わります。',
    privacyLink: 'プライバシーポリシーを読む',
    privacyHref: '/privacy',
  },
  en: {
    title: 'Your photos, in exactly the folders you want.',
    lead: 'Imagefold sorts camera photos by their EXIF: capture date, camera, lens, rating and more. A free app for Mac and Windows.',
    macBadge: 'Download on the Mac App Store',
    winBadge: 'Get it from Microsoft',
    both: 'On your Mac, and on your PC',
    bothText: 'Each version looks at home on its system, and both do the same job.',
    mac: 'macOS 26 or later',
    macNote: 'Listed on the Mac App Store under its former name, “imanage”.',
    macAlt: 'The main window on macOS',
    win: 'Windows 10 (1809 or later) and 11, x64',
    winNote: 'Everything it needs is included. Nothing else to install.',
    winAlt: 'The main window on Windows',
    steps: [
      { h: 'Set the order', p: 'Drag 24 fields, including maker, model, date, lens, F-number and rating, into any order. Save the ones you use often as presets.', img: 'step-order', alt: 'The window with every available field shown' },
      { h: 'See it before it moves', p: 'Drop your photos in and the resulting folders appear first. Not a single photo moves until you say so.', img: 'step-preview', alt: 'A preview of the resulting folders' },
      { h: 'Put it all back', p: 'Every run is recorded, so ⌘Z or Ctrl+Z returns each photo to where it was.', img: 'step-undo', alt: 'The window after an undo' },
    ],
    care: 'Careful with your photos.',
    points: [
      ['Keeps the creation date', 'Each file still shows its original creation date after filing.'],
      ['Never leaves RAW behind', 'RAW files and XMP sidecars with the same name travel with the JPG.'],
      ['Reads star ratings', 'From XMP sidecars and embedded XMP alike.'],
      ['Never erases', 'Nothing is deleted outright. Deletions always go through the Trash or Recycle Bin.'],
    ],
    privacy: 'Your photos never leave your computer.',
    privacyText: 'No personal data collected, no network communication, no analytics. All the work happens on your machine.',
    privacyLink: 'Read the privacy policy',
    privacyHref: '/en/privacy',
  },
} as const
const t = computed(() => TEXT[l.value])
</script>

<template>
  <div class="land">
    <section class="band hero">
      <div class="in hero-in">
        <div>
          <h1>{{ t.title }}</h1>
          <p class="lead">{{ t.lead }}</p>
          <div class="stores">
            <a :href="APP_STORE_URL[l]" target="_blank" rel="noopener"><img :src="`/badges/mac-app-store-${l}.svg`" :alt="t.macBadge" height="48" /></a>
            <a :href="MS_STORE_URL[l]" target="_blank" rel="noopener"><img :src="MS_STORE_BADGE[l]" :alt="t.winBadge" height="48" /></a>
          </div>
        </div>
        <FoldDemo :en="l === 'en'" />
      </div>
    </section>

    <section class="band">
      <div class="in">
        <h2>{{ t.both }}</h2>
        <p class="sub">{{ t.bothText }}</p>
        <div class="two">
          <div>
            <Shot :src="`/shots/win-1-${l}.webp`" :alt="t.winAlt" />
            <h3>Windows</h3>
            <p><strong>{{ t.win }}</strong><br />{{ t.winNote }}</p>
          </div>
          <div>
            <Shot :src="`/shots/hero-${l}.webp`" :alt="t.macAlt" />
            <h3>Mac</h3>
            <p><strong>{{ t.mac }}</strong><br />{{ t.macNote }}</p>
          </div>
        </div>
      </div>
    </section>

    <section id="features" class="band steps">
      <div class="in">
        <div v-for="s in t.steps" :key="s.h" class="step">
          <div><h2>{{ s.h }}</h2><p>{{ s.p }}</p></div>
          <Shot :src="`/shots/${s.img}-${l}.webp`" :alt="s.alt" />
        </div>
      </div>
    </section>

    <section class="band care">
      <div class="in">
        <h2>{{ t.care }}</h2>
        <dl><div v-for="p in t.points" :key="p[0]"><dt>{{ p[0] }}</dt><dd>{{ p[1] }}</dd></div></dl>
      </div>
    </section>

    <section class="band priv">
      <div class="in">
        <h2>{{ t.privacy }}</h2>
        <p>{{ t.privacyText }}</p>
        <a :href="t.privacyHref">{{ t.privacyLink }}</a>
      </div>
    </section>
  </div>
</template>
