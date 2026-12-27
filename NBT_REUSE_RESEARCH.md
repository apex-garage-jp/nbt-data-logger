# NBTデータロガー送信サービス：既存バイナリ流用調査

調査日: 2026-12-28  
対象: 2014 F22 M235i、純正NBT iDrive 4、valinet/nbt-aacp 2026.12.25.154導入済み、myNBT USBアプリBIN生成済み（実車未検証）  
制約: コード実行・実車変更なし。既存ファイルと公開情報の静的確認のみ。

## 結論

**設計どおりのロガー送信サービスは、既存バイナリの組み合わせだけでは成立しない。**

成立するのは次の部分までである。

1. **Wi-Fi AP**: valinet 154の `nbt_wifi` がArcher T2U Nano（`2357:011e`）でWPA2 APとDHCPを提供する。iPhoneは `192.168.105.10` 以降、NBT側は `192.168.105.1`。
2. **HTTP/WebSocketの既存経路**: `nbt_carplay` 内lwIPがWi-Fi側ネットワークを終端し、`192.168.105.1:8000` への接続を `nbt_remote` へ転送する。`nbt_remote` はHTTP/WebSocket、ファイルdownload/upload、terminal、SSH/SFTP共有を持つ。
3. **診断DID取得**: myNBT公式payloadの `nbt_sport` は、設定ファイルでECU/DIDを差し替えられる汎用readerである。TuningHealth用コピーなら8チャンネル枠があり、1枠をDSC `0x29` / DID `DBE5` / 2byte / signed / ÷10 に置き換える設定が書ける。結果はRAMファイル `S3` レコードへ出る。
4. **CDS取得**: myNBT各ページはCDSを購読できる。Performanceはrpm/speed/torque/coolant/oil、G-Forceは加速度・アクセル・ステアリング・ブレーキ接触、Trip and Fuelは燃費・航続・タンク・温度・電池など。

不足するのは、**CDS全項目と診断値を集約し、時刻付きでWi-Fiへ継続送信する常駐サービス**である。既存ページはフォーカス中だけ表示用に購読し、値を外部へ出さない。`nbt_remote` は汎用テレメトリendpointを持たない。したがって、完成形には次のいずれかが必要になる。

- **本命**: QNX SDP 6.5.0で小さな新規QNXサービスをビルドする。CDS購読はmyNBTページ方式かDSI、診断はmyNBT sport-reader方式、送信は `nbt_remote` と同じ通常socketでHTTP/WebSocket化し、Wi-Fi側は既存 `cp_web` 転送に相乗りするか、転送先portを増やす。
- **次善**: valinet側ソースへロガーendpointを追加して再ビルドする。AP/lwIP/WebSocket基盤を直接使えるが、CarPlay本体へ触るため回帰範囲が大きい。
- **暫定実験**: 既存バイナリ＋設定変更＋QNX shell scriptで、TuningHealth readerのRAMレコードを `nbt_remote` のfile downloadでiPhoneからpollingする。ブレーキ圧と一部DIDだけの低頻度確認には使えるが、CDS全項目・10〜20Hz・自動開始・安定運用は満たさない。

つまり「既存バイナリ流用で考える」は、**部品流用としては有効、無改変完成品としては不可**である。QNXビルド要否は、暫定実験なら不要、設計完成形なら必要。

## 既存プロジェクトの確認

### myNBT USBアプリ

- 公式Apps Manager 1.3.3 exeから実行せず抽出した8アプリpayloadがある。Performance、Acceleration、Trip and Fuel、G-Force、Temperatures、Tuning Health、Fault Memory、Boost and Torque。
- 生成BINは静的解析とシミュレーション結合テスト済みだが、実車表示は未検証。特に `srm-mode=1` でHmiMain3DがmyNBTプラグインを走査するか未確認。
- payloadはELF32 i386 QNX。ページlibraryはHUフレームワークlibraryへ依存し、helperは `/usr/lib/ldqnx.so.2` を使う。
- ページ追加や購読項目追加はXML/設定だけではできず、ネイティブ再ビルドが必要であることが既存調査で確定している。

### valinet/nbt-aacp 154

- 154にはlocal wirelessが入っており、T2U Nanoを含む4種のUSB Wi-Fi stickが対象。現在の上流文書では6種まで増えているが、154で安全なのは従来4種として扱うべきである。
- `nbt_wifi` はstick用driver、WPA2-PSK/CCMP AP、DHCP、Ethernet frame link socketを持つ。QNX標準network interfaceとして現れるわけではない。
- Wi-Fi側IP networkは `nbt_carplay` のlwIPで終端する。外部プログラムが通常socketで `192.168.105.1` にbindしても、そのままではWi-Fi側から届かない。
- 例外が `cp_web` で、`192.168.105.1:8000` を `nbt_remote` へ転送する。ロガーを相乗りさせるなら、この転送経路の理解が必須である。
- AP開始条件は、Wirelessでphoneがtickされ、stickが挿さっていること。サーキットでCarPlayを使わない場合でも、APを出すためにはwireless対象phone設定が必要になる可能性が高い。iPhoneを手動でAPへ参加させる場合、SSID/passphraseの取得方法も設計に入れる必要がある。`wifi.conf` で固定SSID/passphraseにできるが、平文保存と近距離からの接続試行を前提に認証を強くする必要がある。

### Metsavend DriveStats

- NBT内CDS telemetry、MOST診断、phone companion、Web UI `192.168.105.1:8000` を持つ近い先行例である。
- ただし主対象はdiesel/ZF 8HPで、N55/6MTの全項目、DSCブレーキ圧、CSV streaming、iPhone native app連携は確認できない。
- companionはAndroid中心で、live gauge pollingは2秒間隔とされる。設計の10〜20Hz送信とは別物である。
- ライセンスと配布条件が不明確な部分があるため、バイナリ流用前提にはしない。方式の参考に留める。

## 項目別判定

| 項目 | 既存流用 | 判定 |
|---|---|---|
| Wi-Fi AP | `nbt_wifi` + T2U Nano | 可。154対象ID、実車報告あり |
| DHCP/IP | `nbt_wifi` + `nbt_carplay` lwIP | 可。`192.168.105.1/24` |
| HTTP | `nbt_remote` | 可。ただし既存endpointのみ |
| WebSocket | `nbt_remote` | 可。ただしiDrive画面・操作用protocol |
| 任意port送信 | なし | 不可。`cp_web` は8000転送が中心 |
| CDS rpm/speed/torque/temps | Performanceページ内 | 取得可、外部送信不可 |
| CDS throttle/steering/G/brake contact | G-Forceページ内 | 取得可、外部送信不可。実車未検証項目あり |
| CDS trip/fuel/battery | Trip and Fuelページ内 | 取得可、外部送信不可 |
| MOST診断DID | `nbt_sport` / `nbt_boost` | 可。reader lockと需要ファイル制御が必要 |
| DSC `22 DBE5` | TuningHealth channels差し替え | 設定上可。実車応答・頻度未検証 |
| 常駐ロガー | なし | 新規QNXサービスが必要 |
| 自動開始/停止 | なし | iPhone側判定＋NBT側状態管理が必要 |
| CSV保存 | iPhone側 | 可。NBT保存不要 |

## CDS

確認できる購読例は次のとおり。

- Performance: `engine.RPMSpeed`、`driving.speedActual`、`engine.torque`、`engine.temperature`。油温・水温はtemperature property内のfieldとして扱われる。
- G-Force: `driving.acceleration`、`driving.acceleratorPedal` の `position`、`driving.steeringWheel`、`driving.brakeContact`。100ms変化通知を要求し、150ms tickで処理する。符号・単位・端点は実車未検証。
- Boost and Torque: `engine.torque` を100ms intervalで購読。
- Trip and Fuel: 燃費、航続距離、タンク、trip、気温、車内温、電池など。

注意点:

- CDSはページがフォーカスされている間だけ更新される設計が基本である。サーキット中にiDrive画面をロガーページへ固定するなら暫定運用は可能だが、カメラ/PDCや他画面へ移ると止まる。
- ページlibrary内の値はRAMファイルへ全量出力されない。logは初回値、極値、拒否、無応答などが中心で、時系列CSVの代替にはならない。
- 「取れる項目は全部」は、CDS property一覧を実車で列挙し、型・単位・更新周期・有効期限を確定してからでないと保証できない。
- アクセルはCDSの0〜100%が取れる可能性がある一方、RaceChrono時代の生値14.51〜80.39%とは別系統である。CSVには生値と正規化値を分け、由来を明記すべきである。

## MOST診断とDSCブレーキ圧

myNBT sport-readerは、MOST `06/F0/050` diagnostic tunnelへUDS ReadDataByIdentifier `0x22` を1件ずつ送る。

- ECU addressとDIDはchannel tableで指定する。
- TuningHealth/Temperaturesはchannelsファイルで上書きできる。
- TuningHealthは8枠、Temperaturesは3枠。G-Force用 `nbt_sport` はchannelsファイルなしでDME fallback 4枠固定である。
- channelsファイル形式は `<ecu> <did> <bytes> <mul> <div> <add> <signed>`。DSCブレーキ圧なら概念上 `29 DBE5 2 1 10 0 1` である。
- 需要ファイルはfocused pageが150msごとに更新し、maskで読むchannelを選ぶ。需要が500ms以上古いと読み取りを止め、出力を消す。10秒需要なしでreader終了。
- replyは `/fs/ram3/tuning-health-did` 等へ `S3 <refused_mask> <reply_ms> <raw> ...` 形式で出る。rawは符号なし表現なので、iPhone側または中継側でsigned変換する。
- reader lockは全reader共通で、同時にMOST tunnelをpollしない設計である。ロガーがreaderを占有すると、他ページの診断値は止まる。

頻度制約が重要である。readerは応答後と送信戻り後の両方で最低250ms待つ。したがって診断DID全体で概ね4Hz未満、複数channelを回すと各channelはさらに下がる。ブレーキ圧だけを優先しても10〜20Hzは期待できない。設計CSVの主時系列はCDS 10Hz前後、ブレーキ圧は低頻度sampleとしてtimestamp付きで混ぜるべきである。

`DBE5` 自体は公開OBDb由来情報で、DSC `0x29`、signed 16bit、÷10 barとされる。ただしF22 M235i実車、NBT MOST経由、応答width、符号、ゼロ点、更新頻度、拒否NRCは未検証である。RaceChronoで取れたことと、NBT内MOST tunnelで同じ宛先へ届くことは別問題である。

## 静的解析観点

### 既存バイナリ流用時の危険箇所

1. **出所と完全性**
   - 公式exe抽出payloadはSHA-256照合済みだが、exe自体は無署名。抽出toolはhash検証やarchive traversal対策が弱いという既存指摘がある。再抽出時はexe hash固定、member名検証、symlink拒否を先に入れる。
   - valinet/Metsavend等のrelease binaryは、version、commit、hash、slot状態を固定しないと再現性がない。154と上流mainの機能差を混同しない。

2. **HMI内実行**
   - myNBTページlibraryはHmiMain3D内で動く。クラッシュや長時間処理はiDrive全体、カメラ、PDC、CarPlay復帰へ波及し得る。
   - startup guard、2分proof、display trial、`disabled`/`attempt` 残留を理解せずに流用すると、表示されない、次回起動で無効化される、古い状態が残る。
   - `srm-mode=1` は現在動いているCarPlay経路を変える。ロガー都合で安易に切り替えない。

3. **Wi-Fi/network**
   - APはWPA2だが、passphrase固定化、既定 `admin/admin`、HTTP Basic、terminal/root権限が組み合わさると、近距離の第三者にNBT root操作面を開く。
   - `nbt_remote` はfile upload/download、terminal、SSH/SFTP、updateまで持つ。ロガー用に有効化するなら、password変更、不要機能off、走行中だけ有効化、接続元制限が必須である。
   - Wi-Fi frame処理はuserspace driverとlwIPが担う。stick抜去、phone離脱、再接続、DHCP再取得、power saveで欠測し得る。CSV側は欠測を補間せず、受信時刻とNBT単調時刻の両方を残す。

4. **診断送信**
   - 許可するのはReadDataByIdentifier `0x22` のみ。DTC clear、routine、coding、security access、write系UDSはロガーから送らない。
   - reader lockを守り、複数readerを同時起動しない。需要ファイルを偽造してreaderを常駐化する場合は、page側需要との競合、lock保持、終了条件を設計する。
   - DID拒否、pending `0x78`、timeout、head unit refusal、late replyを区別する。late replyを次のchannel値として誤認しない。
   - DSCは安全系ECUである。高頻度pollingでDSCやgatewayへ負荷をかけない。既存readerの250ms間隔を短縮する改造はしない。

5. **データ完全性**
   - CDS値には有効期限、単位、符号、端点の未検証がある。生値、換算値、source、sample ageを分けて保存する。
   - ブレーキ圧はbar生換算とpercent正規化を分ける。校正値をsession metadataへ保存する。
   - GPS時刻、iPhone受信時刻、NBT monotonic時刻を混同しない。GoPro同期は開始command時刻だけでなく、映像内eventまたは速度波形相関で補正する。

6. **ライセンス**
   - myNBTはGPL-3.0＋著者表示、MOST/DSI clientはPolyForm Noncommercial。valinetも非商用条件を含む。個人利用でもnotice保持と再配布制限を守る。
   - Metsavendはライセンス確認なしにbinaryやcodeを流用しない。

## 通信・診断送信の安全性

推奨する安全境界は次のとおり。

- NBT側サービスはread-only telemetryのみ。車両へ書く操作を持たない。
- iPhoneからNBTへ送るcommandは、開始、停止、校正値、session ID程度に限定し、任意file path、任意DID、任意ECU、shell commandを受け付けない。
- DID tableはNBT側固定allowlistにする。iPhoneから `29 DBE5` 以外を注入できない。
- WebSocket/HTTPにはsession tokenを必須化し、AP passphraseと分ける。既定passwordを使わない。
- 接続は1台だけ許可し、切断時は診断需要を即時withdrawする。
- 送信queueは上限付きring bufferにし、Wi-Fi遅延時に古いsampleを無制限に溜めない。欠測区間をCSVへ明示する。
- 診断pollingは既存reader間隔を守り、ブレーキ圧優先でも他channelを飢餓させない。拒否されたDIDはsession中再試行を抑制する。
- 走行中はiDrive操作を要求しない。開始はピットアウト検出、停止はピットイン/速度低下/手動のいずれかで、誤停止時は再開可能にする。
- `disable_aacp.txt`、uninstall、slot fallback、password変更手順を実車試験前に用意する。

## 結合テスト項目

### 静的・host側

- payload/BIN hash、manifest、tar member順序、禁止path、重複member、権限、ELF依存libraryを確認する。
- channelsファイルが正確に8行で、DSC行以外が意図したDME値か、`-` 行の扱いが正しいか確認する。
- S3 record parserへ、正常、拒否mask、欠測、古いtimestamp、raw境界値、signed変換、壊れた行を入力する。
- WebSocket/HTTP protocolへ、再接続、重複sample、順序逆転、巨大frame、認証失敗、同時接続を入力する。
- CSV schema、欠測表現、lap/sector付与、GoPro同期offset、校正値保存を確認する。

### QNX/emulator側

- reader需要ファイルの更新、withdraw、500ms失効、10秒終了、lock競合を確認する。
- MOST応答の正常、NRC、pending、timeout、late reply、wrong ECU/DID、width不一致を確認する。
- Wi-Fi AP開始、DHCP、iPhone参加、切断、stick抜去、再挿入、CarPlay無効時の到達性を確認する。
- `192.168.105.1:8000` 転送がCarPlay sessionなしでも成立するか確認する。
- HmiMain3D再起動、startup guard、2分proof、camera/PDC表示、CarPlay復帰を確認する。

### 実車・停車

- 電池電圧を確保し、緊急停止USBとuninstall手順を用意する。
- CDS各項目の端点、符号、単位、更新周期を確認する。アクセル全閉/全開、ステアリング中立/左右、ブレーキ接触、G符号。
- DSC `DBE5` の無踏力、軽踏、強踏、解放後ゼロ戻り、応答頻度、NRCを確認する。
- 他ページreaderとのlock競合、Fault Memory clearを触らないこと、警告灯が出ないことを確認する。
- iPhoneをAPへ手動参加させ、password変更済み `nbt_remote` へ到達できるか確認する。

### 実車・走行

- 低速周回でCDS、ブレーキ圧、GPS、lap line、GoPro開始/停止の時刻差を測る。
- ピットアウト自動開始、ピットイン自動停止、誤検出、手動overrideを確認する。
- Wi-Fi切断、iPhone画面off、background、着信、電池低下時の欠測と復帰を確認する。
- 15分sessionでCPU、温度、HMI遅延、camera/PDC、警告灯、CSV欠測率を確認する。
- 走行後にCarPlay有線/無線、myNBT表示、通常iDrive機能が戻ることを確認する。

## 推奨実装順

1. **暫定実験**: TuningHealth channelsへDSC `DBE5` を入れ、focused page＋reader＋RAM S3 recordを、password変更済み `nbt_remote` file downloadでpollingできるか確認する。目的はブレーキ圧応答と頻度の実測だけに限定する。
2. **CDS列挙**: Performance/G-Force/Tripの既存表示とlogから、実車で取れるCDS項目と符号・端点を確定する。
3. **QNXサービス新作**: CDS購読、診断reader連携、WebSocket送信、認証、ring buffer、需要withdrawを持つ小さな常駐サービスを作る。既存reader lockと250ms間隔を守る。
4. **iPhone app**: GPS、circuit自動認識、lap/sector、GoPro BLE、CSV保存、欠測表示を実装する。
5. **結合試験**: host、QNX/emulator、停車、走行の順で進め、CarPlay/camera/PDC復帰を毎回確認する。

## 最終判定

既存バイナリは、Wi-Fi AP、HTTP/WebSocket転送、CDS購読例、MOST診断readerという部品を提供する。しかし、それらを束ねるロガー送信サービス自体は存在しない。**無改変流用で設計完成形は不可、暫定のブレーキ圧確認は可能、完成形にはQNXビルドが必要**である。
