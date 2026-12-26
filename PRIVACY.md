# Privacy / プライバシー

- No telemetry, accounts, cloud services or internet connections.
- The two apps talk only to each other over your local network (UDP, plus Bonjour announcing the fixed name `MXCrossMac`).
- Messages carry only: the command, a timestamp, a random nonce, a signature, whether the permission is on, whether the cursor is at a screen edge, and how long the mouse has been idle. **They are signed but not encrypted.**
- MXRingTrigger reads only the vendor channel of the Logi Bolt receiver. It does not read keyboard input or pointer movement reports.
- Logs stay in `~/Library/Application Support/MXCrossMac/`. They record times and results, not addresses, app names or input. They are not rotated.

---

- 利用状況の送信、アカウント、クラウド、インターネット接続は一切ありません。
- 2つのアプリがローカルネットワーク内で通信するだけです（UDPと、固定名 `MXCrossMac` のBonjour通知）。
- 送る内容は、コマンド、時刻、乱数、署名、権限の有無、カーソルが画面端にあるか、マウスの無操作時間だけです。**署名はしますが、暗号化はしません。**
- 読み取るのはLogi Boltレシーバーの専用チャネルだけです。キーボード入力やカーソルの動きのデータは読みません。
- ログは上記フォルダにだけ残ります。時刻と結果のみで、アドレス、アプリ名、入力内容は記録しません。自動削除はされません。
