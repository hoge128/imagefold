// サイト全体で共有する定数。URL をハードコードせず、必ずここを参照する。
// 公開先を変える場合はこのファイルだけを書き換えれば済むようにしておく。

/** 公開サイトのオリジン（末尾スラッシュなし） */
export const SITE_ORIGIN = 'https://imagefold.itotsum.com'

/** ソースリポジトリ */
export const REPO_URL = 'https://github.com/hoge128/imagefold'

/** 問い合わせ先 */
export const CONTACT_EMAIL = 'itotsum128lab@gmail.com'

/** Mac App Store のアプリ ID（ASC アプリ ID と同じ） */
export const APP_STORE_APP_ID = '6792631506'

/**
 * ストアフロント別の Mac App Store URL。
 * `mt=12` は Mac App Store（macOS アプリ）を指す。
 * 国コードを省いた `https://apps.apple.com/app/id<ID>` は閲覧者の国へ転送されるが、
 * ページの言語と表示ストアフロントを一致させたいので国コード付きを使う。
 *
 * URL 中のスラッグはストアフロントごとに異なる（日本は `imanage`、米国は
 * `imanage-photo-organize`）。合わないと 301 を 1 回踏むので、変更時は
 * `curl -sI <URL>` が 200 を返すことを確認すること。
 */
export const APP_STORE_URL = {
  ja: `https://apps.apple.com/jp/app/imanage/id${APP_STORE_APP_ID}?mt=12`,
  en: `https://apps.apple.com/us/app/imanage-photo-organize/id${APP_STORE_APP_ID}?mt=12`,
} as const

/** Microsoft Store の製品 ID */
export const MS_STORE_ID = '9N9NPGXFV29C'

/** 言語別の Microsoft Store URL */
export const MS_STORE_URL = {
  ja: `https://apps.microsoft.com/detail/${MS_STORE_ID}?hl=ja-JP&gl=JP`,
  en: `https://apps.microsoft.com/detail/${MS_STORE_ID}?hl=en-US&gl=US`,
} as const

/** Microsoft の公式バッジ（Microsoft が配信している画像をそのまま使う） */
export const MS_STORE_BADGE = {
  ja: 'https://get.microsoft.com/images/ja%20dark.svg',
  en: 'https://get.microsoft.com/images/en-us%20dark.svg',
} as const

/** 対応言語。先頭が既定（サイトのルートに置く言語）。 */
export const LOCALES = ['ja', 'en'] as const

/** hreflang の x-default に指定する言語 */
export const DEFAULT_HREFLANG = 'en'

// Microsoft Store の審査が終わり、配信が始まったら true にする。
// false の間は、リンクの代わりに灰色の「近日配信予定」を出す
export const MS_STORE_LIVE = false
