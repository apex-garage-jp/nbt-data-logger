# NBT Data Logger（iPhone個人用）

NBTからWi-Fi WebSocketで車両データを受信し、GPSラップタイムと合わせて
iPhone内にCSV保存するSwiftUIアプリ。設計は
`../../nbt-usb-apps/DATA_LOGGER_DESIGN.md` 参照。

## 機能

- NBT WebSocket受信（既定 `ws://192.168.105.1:8765`、画面で変更可）
- 車両情報全表示（回転数・速度・アクセル・ブレーキ圧/％・ステアリング・
  横/前後G・トルク・水温・油温・ブースト）
- GPSによる日本の主要サーキット自動認識（15レイアウト、手動選択も可。座標・ラインは `../../circuits.json` と同一）
- ラップ/セクター計測、ベスト・理論ベスト・ベストとの差表示
- ピットアウト自動開始（40km/h超を3秒継続）、
  ピットイン自動終了（60秒以上記録後、5km/h未満を20秒継続）
- GoPro HERO8 Bluetooth LE 録画開始・停止（記録開始/停止と連動）
- CSV保存（Documents）と共有シート

## WebSocket JSON形式

NBT側は10〜20Hzで次のJSONを送る想定。欠損項目は省略可（CSVでは空欄）。

```json
{"timestamp_ms":1700000000000,"rpm":6500,"speed_kmh":120.5,
 "accelerator_percent":100,"brake_pressure_bar":0,"brake_percent":0,
 "steering_angle_deg":12,"lateral_g":0.8,"longitudinal_g":-0.2,
 "torque_nm":420,"coolant_c":95,"oil_c":121,"boost_bar":0.9}
```

## Xcodeでの個人署名手順

1. Macで `NBTDataLogger.xcodeproj` を開く
2. ターゲット `NBTDataLogger` → Signing & Capabilities で
   Teamに自分のApple ID（Personal Team）を選択
3. Bundle Identifier `com.example.NBTDataLogger` を
   自分用の一意なIDに変更（例: `com.<名前>.NBTDataLogger`）
4. iPhoneをUSB接続し、実行先にそのiPhoneを選んで Run
5. iPhone側で 設定 → 一般 → VPNとデバイス管理 から
   開発者を信頼する
6. 初回起動時に位置情報・Bluetooth・ローカルネットワークを許可する

無料のPersonal Team署名では、アプリは約7日で期限切れになるため、
サーキット前に再インストール（Run）しておくこと。

## モック・テスト

- `Tools/mock_nbt_server.py`: NBTの代わりに車両データを10Hzで送る
  WebSocketモック（要 `pip install websockets`）。
  アプリのURLを `ws://<PCのIP>:8765` に設定して受信確認できる。
- `Tools/integration_test.py`: WebSocket JSON → ラップ判定 → CSV の
  結合シミュレーション（Swift側と同じ交差判定・CSV項目）。
- `Tests/LoggerLogicTests.swift`: Xcodeでテストターゲットを追加して実行する
  単体テスト（JSONデコード、サーキット検出、CSVヘッダ）。

## 静的解析・テスト実行結果（2026-12-28）

- 結合シミュレーション: **PASS**（ラップ1回=40000ms、CSV 7行、
  欠損項目の空欄を確認）
- Info.plist: パースOK
- 全Swiftファイル: 括弧バランス確認OK、pbxprojのファイル参照実在確認OK
- Swift構文/型チェック・ビルド・単体テスト実行: **未実行**。
  作成環境（Linux VM）にSwift/Xcodeツールチェーンがないため。
  MacのXcodeで初回ビルド時にエラーが出る可能性がある
  （特に手書きの `project.pbxproj` とGoPro BLE周り）。

## 未検証事項

- DSC `22 DB E5` がNBTのMOST診断経由で読めるか、更新頻度と安定性
- CDS各項目の取得可否と更新頻度（NBT側ロガーサービス自体が未実装）
- GoPro HERO8 BLEコマンド（開始 `03 01 01 01` は公開情報、
  停止 `03 01 01 00` は推定）の実機動作
- サーキット座標・スタート/フィニッシュライン・セクター位置は概算の仮置き。
  実走ログで補正が必要
- iPhone内蔵GPS（約1Hz）でのラップ判定精度
- バックグラウンド記録（位置情報の「常に許可」が必要な場合あり）
- ロガー使用時のバックカメラ/PDC/CarPlay復帰

## GitHub Actionsでビルド（Macなし）

リポジトリ直下の `.github/workflows/ios-build.yml` が、macOSランナーで
未署名IPAをビルドしてArtifactsにアップロードする。

1. `workspace/nbt-data-logger` の中身をGitHubリポジトリへpushする
2. GitHubのActionsタブで `Build iOS app` を実行する
3. 完了後、Artifactsから `NBTDataLogger-unsigned-ipa` をダウンロードする
4. WindowsでSideStoreまたはSideloadlyを使い、無料Apple IDで署名して
   iPhoneへインストールする
5. 無料Apple IDの署名は約7日で期限切れになるため、走行前に更新する

公開リポジトリではmacOSランナーを無料で使える場合がある。非公開
リポジトリでは利用枠を多く消費するため、GitHubの料金・無料枠を確認すること。

## OBDLink MX+ 接続（2026-12-29追加、実機未検証）

画面の「MX+接続」ボタンでOBDLink MX+に接続し、回転数（010C）・
アクセル（0111、スロットル開度）・ブレーキ圧（DME宛て 22 58 B7、
raw=bar仮説・全力112=100%）・速度（010D）・水温（0105）・
油温（015C、対応可否不明）をポーリングして表示・CSV記録する。
接続中はNBT polling / WebSocketよりOBD側の値を優先する。
読み取りのみで、書き込み系コマンドは実装していない。

注意: MX+はBluetooth Classic (SPP) で、iOSではExternalAccessory
（プロトコル `com.obdlink`）経由になる。MFi Product Plan登録は
本来App Store審査用の手続きのため、個人サイドロード（無料署名）で
実際にセッションが開けるかは未検証。開けない場合はこの機能は使えない。
事前にiPhoneのBluetooth設定でMX+とペアリングしておくこと。
標準PIDも含め全項目をDME物理アドレス7E0宛てに統一している
（ヘッダ切替の遅延回避）。DMEが7E0宛ての標準PIDに答えるかも未検証。

### Veepeak OBDCheck BLE+ 対応（2026-12-29追加、実機未検証）

画面の「Veepeak」ボタンでBLEアダプタにも接続できる。ATコマンド層は
MX+と共通で、トランスポートだけ差し替えている。Veepeak BLE系は
一般に GATT service FFF0 / notify FFF1 / write FFF2 のELM327互換
シリアルとされるが、個体・ファームで異なる可能性があり実機未検証。
スキャンは名前（VEEPEAK / OBDCheck）で選び、サービスUUIDでは絞らない。
MX+・Veepeakとも実機接続は未検証。
