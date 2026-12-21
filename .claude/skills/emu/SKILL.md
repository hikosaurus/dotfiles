---
description: "Android Emulator / iOS Simulator の使用権を取得・解放 (複数 worktree の並行作業で 1 台を順番に使う)"
argument-hint: "[android|ios|release|status]"
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/scripts/emu.sh *)
---

複数の worktree で Flutter/Android/iOS を並行開発するとき、Android Emulator と iOS Simulator はそれぞれ 1 台だけ起動し、worktree 間で順番に使う (メモリ節約のため)。
使用権を持てるのは 1 つの worktree だけで、他の worktree は解放されるまで待つ。

- Android: `EMU_ANDROID_AVD` (未指定なら `emulator -list-avds` の先頭) の AVD。起動中ならそれを使い、なければ起動する
- iOS: `EMU_IOS_DEVICE` (未指定なら起動中の iPhone、なければ最新ランタイムの最新 `iPhone NN`)
- 使用権は `<プロジェクトルート>/.emu/<platform>.lease` に保存される (プロジェクトルート = メインの worktree。`/.emu/` は `.git/info/exclude` に自動追加される)
- 持ち主の worktree が削除されていれば、使用権は自動で解放される
- 使用権を取れなかったときは、解放し忘れでないか確認する。最後に使われてから 5 分 (`EMU_STALE_SECONDS`) 以上経ち、持ち主の worktree でデバイスを使うプロセス (`flutter run` 等) もなければ、解放し忘れとみなして解放し、取得をリトライする (スクリプトが自動で行う)

## 手順

スクリプト: `${CLAUDE_SKILL_DIR}/scripts/emu.sh` (以下 `emu.sh`)。必ず対象 worktree のディレクトリで実行すること。

1. `$ARGUMENTS` に応じて実行する
   - `android` / `ios` => 使用権を取得する (手順 2)
   - 値なし => プロジェクトの対象プラットフォームを判断して取得する。判断できなければユーザーに確認する
   - `release` => `emu.sh release` (デバイスも停止するなら `emu.sh release --shutdown`)
   - `status` => `emu.sh status` の結果を簡潔に報告する

2. 使用権を取得する
   1. まず `emu.sh acquire <android|ios> --no-wait` を実行する
      - 成功 => 標準出力の最終行がデバイスID
      - exit 3 (他の worktree が使用中) => 使用中の worktree をユーザーに伝え、`emu.sh acquire <android|ios>` を **バックグラウンド実行 (`run_in_background: true`)** して完了通知を待つ。待っている間は、デバイスを使わない作業 (実装・静的解析・ユニットテスト等) を進めてよい
   2. 取得したデバイスIDを報告する

3. 使用権を持っている間は次のルールを守ること
   - flutter コマンドは必ず `-d <デバイスID>` を付ける (例: `flutter run -d emulator-5554`)
   - adb は必ず `-s <デバイスID>` を付ける
   - `xcrun simctl` は `booted` ではなく UDID を指定する
   - デバイスを操作する前 (flutter / adb / simctl の実行前) に、毎回 `emu.sh id <android|ios>` で使用権を確認し、出力されたデバイスIDを使う
     - 最後に使った時刻が更新され、解放し忘れとみなされるのを防ぐ
     - 使用権がなければ exit 1 → 手順 2 からやり直す (5 分使わずにいて、他の worktree に解放された場合など)
   - 使用権がないときはデバイスを操作しない。デバイスの停止・再起動 (`adb kill-server`、`xcrun simctl shutdown all` 等) もしない

4. デバイスでの動作確認が終わったら、すぐに `emu.sh release <android|ios>` で使用権を解放する
   - 次の worktree がすぐ使えるよう、デバイスは停止しない (`--shutdown` は付けない)
   - `flutter run` を起動したままならプロセスを終了してから解放する
   - 作業の途中でも、しばらくデバイスを使わないなら解放し、必要になったら再取得する

## 設定 (環境変数)

| 変数 | 内容 |
| --- | --- |
| `EMU_ANDROID_AVD` | 使用する AVD 名 (default: `emulator -list-avds` の先頭) |
| `EMU_IOS_DEVICE` | 使用する Simulator の UDID or 名前 (default: 起動中の iPhone → 最新の `iPhone NN`) |
| `EMU_WAIT_TIMEOUT` | 待機の上限秒数 (default: 3600, `0` で無制限) |
| `EMU_STALE_SECONDS` | この秒数使われていない使用権を、解放し忘れとみなして解放する (default: 300, `0` で無効) |
| `EMU_HEADLESS` | `1` でウィンドウを表示しない |
| `EMU_STATE_DIR` | 状態保存先 (default: `<プロジェクトルート>/.emu`) |

## トラブル時

- 使用権が解放されずに残っている (セッションが落ちた等) => `emu.sh release <platform> --force`
