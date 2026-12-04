<img src="docs/images/100percent-vibe-coded.webp" align="right" width="140" alt="100% VIBE-CODED">
<img src="docs/images/spacer.png" align="left" width="140" height="1" alt="">

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.webp">
    <img src="docs/images/icon-light.webp" width="128" height="128" alt="Sciaのアイコン">
  </picture>
</p>

# Scia

Scia（シア、/ˈʃi.a/）はストリーミングAPIに対応した、手触りの良いiOS向けMastodonクライアントです。

[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/eai04191/scia)

<!-- generated:testflight -->

TestFlight: https://testflight.apple.com/join/6g69MEf8

<!-- /generated:testflight -->

<p align="center">
  <img src="docs/images/screenshot-timeline.webp" width="260" alt="読んでいる途中に届いた新着が上に溜まっているホームのタイムライン">
  <img src="docs/images/screenshot-compose.webp" width="260" alt="タイムラインの上で写真を3枚添付し、ハッシュタグの候補を出した投稿欄">
  <img src="docs/images/screenshot-ticker.webp" width="260" alt="ステータスバーに表示されたお気に入りの通知">
</p>

## 特徴

- ストリーミングに対応し、タイムラインを見ながら投稿やリアクション、リンク先の閲覧ができる
- 通知タブを開かなくても、自分への反応がステータスバーに流れて気づける
- バックグラウンドからの復帰や再接続のときも取りこぼしや重複なくタイムラインがつながる
- HIGに沿った美しく滑らかなインターフェイス
- アニメーションの途中でも操作を受け付け、どこで止めても破綻しない
- 必要なリクエストだけを送り、スペックの低いサーバーでも快適に使える

[すべての機能のリスト](FEATURES.md)

## 動作環境

- iOS 26以降（27以降での使用を推奨）
- 接続先としてMastodon 4.7の最新版でのみ動作を確認

## ビルド

必要なもの:

- Xcode 26以降
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- [SwiftLint](https://github.com/realm/SwiftLint)（`make lint`と`make check`で使う）
- [Go](https://go.dev/) 1.25以降（開発用ツールの実行で使う）
- [WebP](https://developers.google.com/speed/webp)の`cwebp`（READMEのアイコンを書き出す`make readme-icons`と、スクリーンショットを撮る`make readme-screenshots`で使う）

```bash
brew install xcodegen swiftlint webp go
```

`Scia.xcodeproj`はコミットしていないので、`project.yml`から生成します。

```bash
make generate
```

シミュレーター向けにはそのままビルドできます。

```bash
make build
```

実機で動かすときは、`Config/Local.xcconfig`に署名用のチームIDを設定します。このファイルはコミットしません。

```
DEVELOPMENT_TEAM = <チームID>
```

## 構成

- `Packages/SciaCore`: UIに依存しないロジック（モデル、APIクライアント、ストリーミング、タイムラインの状態管理）UIKit／AppKit／SwiftUIをimportしない
- `App/Sources`: iOSアプリ（UIKitライフサイクル）
- `project.yml`: XcodeGenの定義

## テスト

```bash
make test-core
```

SciaCoreのテストをmacOS上で走らせます。シミュレーターは不要ですが、macOS 26以降が必要です。

```bash
make test SIM='iPhone 16 Pro'
```

アプリのテストをシミュレーターで走らせます。`make check`はlint、SciaCoreのテスト、ビルド、警告の検出をまとめて行います。

## 謝辞

<!-- generated:acknowledgments -->

Sciaは次のクライアントから多くの影響を受けています

- [SubwayTooter](https://github.com/tateisu/SubwayTooter)
- [Metatext](https://metabolist.org/)
- [iMast](https://cinderella-project.github.io/iMast/)
- [DAWN](https://noppe.dev/dawn/)
- [Mona](https://mastodon.social/@MonaApp)
- twitcle plus
- [Hel1um](https://www.tumblr.com/hel1um)

<!-- /generated:acknowledgments -->

## ライセンス

ソースコードは[MIT No Attribution（MIT-0）](LICENSE)で公開しています。ただし、名称とアプリアイコン・ロゴは除きます。

次のものには、それぞれのライセンスが適用されます。

<!-- generated:licenses -->

<details>
<summary>Boring Avatars（MIT）</summary>

Copyright (c) 2021 boringdesigners

撮影用シナリオのアバターや写真の模様を描く`App/Sources/Debug/Scenario/ScenarioArtwork.swift`は、Boring Avatarsの描画処理を移植したもので、ファイルの先頭に記載したMIT Licenseが適用されます。

- [配布元](https://github.com/boringdesigners/boring-avatars)

</details>

<details>
<summary>FediDB（CC BY 4.0）</summary>

FediDB

ログイン画面で表示するサーバーの候補。FediDBのサーバーデータセットからMastodonとその派生サーバーを抽出し、月間アクティブユーザー数が多い順に並べて使用しています。

- [配布元](https://fedidb.com/datasets)
- [ライセンス（CC BY 4.0）](https://creativecommons.org/licenses/by/4.0/)

</details>

<details>
<summary>gemoji（MIT）</summary>

Copyright (c) 2019 GitHub, Inc.

投稿欄の入力補完でUnicode絵文字を“:+1”や“:thumbsup”のように入力して検索するためのショートコード。

- [配布元](https://github.com/github/gemoji)
- [ライセンス（MIT）](https://github.com/github/gemoji/blob/master/LICENSE)

</details>

<details>
<summary>Twemoji（CC BY 4.0）</summary>

Copyright Twitter, Inc and other contributors

設定で“Twemoji”を選んだときに表示する絵文字の画像。SVGをカラーフォント（TrueType、COLR形式）に変換して使用しています。

- [配布元](https://github.com/jdecked/twemoji)
- [ライセンス（CC BY 4.0）](https://creativecommons.org/licenses/by/4.0/)

</details>

<details>
<summary>Unicode CLDR（Unicode License v3）</summary>

Copyright © 2015-2024 Unicode, Inc.

投稿欄の絵文字検索に使う日本語・英語の名称とキーワード（CLDRの絵文字アノテーション）。

- [配布元](https://github.com/unicode-org/cldr-json)
- [ライセンス（Unicode License v3）](https://github.com/unicode-org/cldr-json/blob/48.2.3/LICENSE)

</details>

<details>
<summary>Unicode Emoji（Unicode License v3）</summary>

Copyright © 1991-2026 Unicode, Inc.

投稿欄の絵文字ピッカーに並べるUnicode絵文字のリストとカテゴリ（emoji-test.txt）。

- [配布元](https://www.unicode.org/emoji/)
- [ライセンス（Unicode License v3）](https://www.unicode.org/license.txt)

</details>

<!-- /generated:licenses -->

## 名称とアイコン・ロゴ

「Scia」という名称と、アプリアイコン・ロゴ（`App/Resources/AppIcon.icon`、`App/Resources/AppIconLight.icon`、そこから書き出した`docs/images/icon-*.webp`）は、MIT-0の対象に含めません。

ソースコードは自由に改変・再配布できますが、改変したものやビルドしたものを配布するときは、Sciaとは別の名称とアイコン・ロゴに差し替えてください。作者が作ったものと見分けられるようにするためです。自分の端末で動かすためにビルドするだけなら、差し替えなくて構いません。
