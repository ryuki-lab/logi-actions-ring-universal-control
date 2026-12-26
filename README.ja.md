# ロジクールのActions Ringを2台のMacで使う（ユニバーサルコントロール対応）

[English](README.md)

ユニバーサルコントロールで1台のマウスを2台のMacで使うとき、**MX Master 4の親指ボタン（Actions Ring）をどちらのMacでも使えるようにする**ツールです。

ユニバーサルコントロールでは、マウスをつないだMacでしか親指ボタンが効きません。このツール（**MXCrossMac**）は、カーソルがあるほうのMacにActions Ringを出します。

> 非公式のプロジェクトです。Logitech（ロジクール）およびAppleとは関係ありません。「Logi」「MX Master」「Logi Options+」「Actions Ring」は各社に帰属します。

## 使える環境

| 使い方 | 対応 |
|---|---|
| MX Master 4をLogi Bolt USBレシーバーでつなぎ、2台のMacをユニバーサルコントロールで使う | ○ |
| MX Master 4をBluetoothで直接つなぐ | × |
| Logi FlowやEasy-Switchでマウスを切り替える | 不要（マウス自体がもう1台へつながるため） |
| ほかのロジクール製マウス | 未確認 |

## 仕組み

```mermaid
flowchart LR
  M["MX Master 4<br>親指ボタン"] -->|Logi Bolt| T["マウスをつないだMac<br>MXRingTrigger"]
  T -->|"署名付きメッセージ<br>ローカルネットワークのみ"| R["もう1台のMac<br>MXRingReceiver"]
  R -->|ショートカット| A["Actions Ringが開く"]
```

1. カーソルがもう1台へ移ると、Logi Options+は親指ボタンの通知を受け取らなくなります。
2. **MXRingTrigger**（マウスをつないだMac）が、HID++の一時的な設定で通知をオンに戻し、押されたことを検知します。
3. 署名付きのメッセージを、ローカルネットワーク経由で **MXRingReceiver**（もう1台のMac）へ送ります。
4. MXRingReceiverが、Actions Ringを開くショートカットを押します。

カーソルがマウスをつないだMacにある間は、いつもどおりLogi Options+が処理します。

## 必要なもの

- macOS 13以降のMac 2台（同じローカルネットワークで、ユニバーサルコントロールを設定済み）
- **Logi Bolt USBレシーバー**で接続したMX Master 4（Bluetoothでの直接接続は非対応）
- 両方のMacのLogi Options+と、そのActions Ring機能
- Xcode Command Line Tools（`xcode-select --install`）

macOS 27とAppleシリコンで開発・使用しています。ほかの環境では未確認です。

## インストール

**両方の**Macでソースをダウンロードします。

```sh
git clone https://github.com/ryuki-lab/logi-actions-ring-universal-control.git
cd logi-actions-ring-universal-control
```

**1. マウスをつないだMac**

```sh
./scripts/install.sh trigger
```

`~/Library/Application Support/MXCrossMac/secret.key` にランダムな鍵が作られます。AirDropなどでもう1台へコピーしてください。パスワードと同じように扱ってください。

**2. もう1台のMac**

```sh
./scripts/install.sh receiver ~/Downloads/secret.key
rm ~/Downloads/secret.key
```

- **システム設定 → プライバシーとセキュリティ → アクセシビリティ**（新しいmacOSでは「デバイスの制御とデータへのアクセス」）で `MXRingReceiver` を許可します。ローカルネットワークへのアクセスを聞かれたら許可します。
- **Logi Options+ → Actions Ring → 設定** で、キーボードショートカットに `Control + Option + Shift + R` を登録します。
- **Logi Options+を再起動します。** 手元では、裏で動くエージェントを再起動するまで新しいショートカットが効きませんでした。Macの再起動でもかまいません。

**3. 1台目から確認**

```sh
~/Applications/MXRingTrigger.app/Contents/MacOS/MXRingTrigger --status
~/Applications/MXRingTrigger.app/Contents/MacOS/MXRingTrigger --open-ring
```

## 設定

`~/Library/Application Support/MXCrossMac/` にJSONファイルを置くと変更できます（なくても動きます）。変更後はアプリを再起動してください。

| ファイル | 項目 | 初期値 | 内容 |
|---|---|---|---|
| `trigger.json` | `peerHost` | `""` | 受信側のIPv4アドレス。空なら自動で探す |
| `trigger.json` | `peerPort` | `49152` | `peerHost` を指定したときのポート |
| `trigger.json` | `probeTimeoutMs` | `60` | Wi-Fiが遅いときに増やす（10〜500） |
| `receiver.json` | `listenPort` | `49152` | UDPポート |
| `receiver.json` | `bindAddress` | `"0.0.0.0"` | 待ち受けるアドレス |
| `receiver.json` | `advertise` | `true` | Bonjourで知らせる |
| `receiver.json` | `shortcutKeyCode` | `15`（R） | macOSの仮想キーコード |
| `receiver.json` | `shortcutModifiers` | `["control","option","shift"]` | Logi Options+の登録と合わせる |
| `receiver.json` | `premiereSideButtons` | `false` | Premiere Proで「戻る／進む」を「取り消す／やり直す」にする |

## よくある質問

**再起動のたびに何か開く必要はありますか？** ありません。2つのアプリもLogi Options+の常駐プログラムも、ログイン時に起動する設定です。Logi Options+の画面は閉じたままで使えます。

**インターネットに何か送りますか？** 送りません。2台のMacの間だけで通信します。詳しくは[PRIVACY.md](PRIVACY.md)へ。

**なぜ「アクセシビリティ」の許可が必要ですか？** キーを押す操作をするアプリに、macOSが求めるためです。Actions Ringのショートカットと、任意のPremiere Pro用ボタンに使います。

**完成版のダウンロードはありませんか？** Appleの公証を受けていないアプリは警告が出るため、今はソースからコマンド1つで作る形にしています。

## 制限

- カーソルがMacを移った直後の約1秒は、ボタンが反応しないことがあります。
- カーソルの場所は、画面端で止まっていることと直前のマウス操作から推定しています。まれに間違えることがあります。
- 2台の時計のずれは60秒以内である必要があります。
- 受信側をビルドし直すと、システム設定での許可がもう一度必要になることがあります。
- Logi Options+の更新で動かなくなる可能性があります。

## うまく動かないとき

- **`--open-ring` でもう1台にリングが出ない:** そのMacのLogi Options+を再起動し、ショートカットと権限を確認します。
- **`--open-ring` では出るのにボタンでは出ない:** 設定フォルダの `trigger.log` に `MX Master 4 found` があるか確認します。

## アンインストール

```sh
./scripts/uninstall.sh          # 設定と鍵は残す
./scripts/uninstall.sh --purge  # 設定と鍵も消す
```

## ライセンス

[MIT](LICENSE)。[PRIVACY.md](PRIVACY.md) と [SECURITY.md](SECURITY.md) もご覧ください。
