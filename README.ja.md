<p align="right">
  🌐 <a href="README.md">English</a> · <a href="README.es.md">Español (ES)</a> · <a href="README.es-419.md">Español (LatAm)</a> · <a href="README.pt-BR.md">Português (BR)</a> · <a href="README.pt-PT.md">Português (PT)</a><br>
  <a href="README.fr.md">Français</a> · <a href="README.it.md">Italiano</a> · <a href="README.de.md">Deutsch</a> · <a href="README.pl.md">Polski</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.hi.md">हिन्दी</a> · <strong>日本語</strong> · <a href="README.ko.md">한국어</a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

<div align="center">

# OpenJump Studio

**iPhoneでジャンプ高、バーベルの速度、関節角度を測定できます。**

動画を撮影するか、写真アプリから選択します。オフラインでも、試技をコマ送りで確認し、記録の変化を追えます。

**[App Storeからダウンロード](https://apps.apple.com/app/id6850424731)** · [OpenJump · Android](https://github.com/cortig00/OpenJump)

iOS 16+ · 無料・オープンソース · [GPL-3.0-or-later](https://www.gnu.org/licenses/gpl-3.0.html)

</div>

<p align="center">
  <img src="docs/screenshots/ja-JP/01_performance_lab.png" width="31%" alt="ジャンプの映像と測定結果">
  <img src="docs/screenshots/ja-JP/02_jump_analysis.png" width="31%" alt="ジャンプ高と滞空時間">
  <img src="docs/screenshots/ja-JP/03_velocity_training.png" width="31%" alt="ベンチプレス5回のバー速度">
</p>

<details>
<summary>スクリーンショットをもっと見る</summary>

<p align="center">
  <img src="docs/screenshots/ja-JP/04_video_analysis.png" width="31%" alt="踏み切りと着地のフレーム選択">
  <img src="docs/screenshots/ja-JP/05_rep_analysis.png" width="31%" alt="プレートの直径を使った校正">
  <img src="docs/screenshots/ja-JP/06_philosophy.png" width="31%" alt="分析項目の選択">
</p>

</details>

## 測定できる項目

- **ジャンプ｜** 踏み切りと着地を指定すると、滞空時間からジャンプ高を推定します。ドロップジャンプでは最初の接地も指定すると、接地時間とリアクティブストレングス指数（RSI）を確認できます。立ち幅跳びの距離も測定できます。
- **バー速度（実験機能）｜** プレートの直径など、長さが分かっているものを使って映像の縮尺を設定します。バーの動きを追跡し、反復ごとの速度、可動域、速度低下率を比較できます。
- **可動性とフォーム｜** 静止画で関節角度を測り、左右の差を確認できます。2本の動画を並べて再生し、フォームの違いを見比べることもできます。

## 選手の記録管理

選手ごとに試技を保存し、グループを作成して、練習日ごとの結果を比較できます。結果カードやPDFレポートの共有、測定値のCSV出力、Android版OpenJumpのバックアップの読み込みに対応しています。

カメラを固定し、撮影角度と測定手順をそろえてください。フレームの選択や校正によって推定値は変わります。OpenJumpはスポーツのパフォーマンス評価用で、医療診断には使用できません。

## プライバシー

分析は端末内で行います。アカウント登録や定期購入は不要で、広告表示や利用状況の追跡もありません。共有する内容は自分で選べます。手動バックアップは暗号化されません。アプリ内に保存した動画は端末のiCloudバックアップに含まれないため、元の動画を残すか、ZIPバックアップに含めてください。 [アプリのプライバシー](https://apps.apple.com/app/id6850424731#privacy)

## サポート

[不具合を報告](https://github.com/cortig00/OpenJump-iOS/issues/new) · [メールで問い合わせる](mailto:openjump.app@gmail.com) · [開発を支援](https://buymeacoffee.com/cortig00)

iPhoneの機種、アプリとiOSのバージョン、問題の再現手順をお知らせください。個人情報や非公開の練習動画は送らないでください。
