# NBTデータロガー

RaceChronoを使わず、NBTから車両データを取得してiPhoneにCSV保存するためのプロジェクト。

## 成果物

- `ios/`: 個人用iPhoneアプリ（SwiftUI）、モックサーバー、結合テスト
- `circuits.json`: 日本主要サーキット15レイアウト
- `NBT_REUSE_RESEARCH.md`: 既存NBTバイナリ流用可否、静的解析観点、結合テスト項目
- `.github/workflows/ios-build.yml`: GitHub Actionsで未署名IPAをビルド

## 現在の判定

iPhone側、サーキットDB、送信プロトコル、シミュレーターは用意できた。
ただし、既存NBTバイナリ無改変では、CDS全項目とDSCブレーキ圧を集約して
Wi-Fiへ継続送信する常駐サービスは成立しない。

流用可能な部品はあるが、完成形にはQNX SDP 6.5.0で小さな新規QNXサービスを
ビルドする必要がある。暫定実験として、TuningHealth readerへDSC `DBE5`を
設定し、RAMレコードをpollingしてブレーキ圧応答と頻度だけ確認する道がある。

## 静的解析・結合テスト

- iOS結合シミュレーション: PASS（ラップ40000ms、CSV生成、欠損空欄）
- `circuits.json`: JSON構文OK
- GitHub Actions workflow: YAML構文OK
- 秘密情報らしき文字列: 実値なし（password変更等の注意書きのみ）
- Swiftビルド/型チェック: 未実行。GitHub ActionsのmacOSランナーで確認する
- NBT実車、DSC `22 DBE5`、GoPro BLE、GPSラップ精度: 未検証

## 次の手順

1. このフォルダをGitHubへpushし、ActionsでIPAビルドを確認する
2. Archer T2U Nanoを購入し、USB ID `2357:011e` を確認する
3. SideStoreまたはSideloadlyでiPhoneへ入れる
4. 暫定実験でブレーキ圧応答と頻度を確認する
5. QNXビルド環境を用意するか判断する
