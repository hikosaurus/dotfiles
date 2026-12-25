---
description: "Github Issue の対応 (worktreeで実装してPR作成)"
---

GitHub Issue の対応を以下の手順に厳格に従って実行してください。

1. コマンド引数の確認  
   - $ARGUMENTS が数字であることを確認. 未指定/数字でない場合は、引数不正のエラー表示をして終了.
   - $ARGUMENTS が数字である場合、以後これを `ISSUE_NUMBER` とする.

2. 親Issue の確認
   - 次のコマンドで `ISSUE_NUMBER` の親Issue を取得する (親がなければ空).
     ```
     gh api 'repos/{owner}/{repo}/issues/${ISSUE_NUMBER}' --jq '.parent_issue_url // empty | split("/") | last'
     ```
   - 親Issue がある場合は、子Issue だけでは進めない. 親Issue の番号を新たな `ISSUE_NUMBER` として、親がなくなるまでこの確認を繰り返す (最上位の Issue を対応対象にする).
   - 対応対象を親Issue に切り替えた場合は、「#{指定された番号} は #{親Issue番号} の sub-issue のため、#{親Issue番号} として対応します」とユーザーに伝える.

3. sub-issue の確認
   - `gh api repos/{owner}/{repo}/issues/${ISSUE_NUMBER}/sub_issues --paginate --jq '.[] | "\(.number)\t\(.state)\t\(.title)"'` で sub-issue を取得する.
   - sub-issue がない場合: 手順 4 以降を `ISSUE_NUMBER` に対して実行する.
   - sub-issue がある場合 (close 済みのみの場合も含む): 後述の「sub-issue がある場合の対応」に従う.

4. 環境確認とブランチ/worktreeの作成
   - 作業ブランチ命名規則: `feature/{ISSUE_NUMBER}-{*:対応内容の簡潔な要約}`
   - worktree作成パス: `{PROJECT_ROOT}/.worktrees/feature-{ISSUE_NUMBER}`
     - `.claude/worktrees/` は protected paths であり実行中の権限許可が求められてしまうので、使用しない
   - worktree の操作に `EnterWorktree` / `ExitWorktree` ツールは使わない. git コマンドと `cd` で行う.
     - 作成: `git worktree add {worktreeパス} {ブランチ}` (新規ブランチは `git fetch` 後に `git worktree add -b {ブランチ} {worktreeパス} origin/develop`. sub-issue の場合は `origin/{親ブランチ}` から)
     - 入る: `cd {worktreeパス}`
   - Issue #\${ISSUE_NUMBER} に対応する作業ブランチがリモート/ローカルに存在するか, worktreeが存在するか を確認し、
     - (作業ブランチなし)
       - 作業ブランチ命名規則に従って worktree を作成し、worktree に入る.
       - `develop` ブランチ最新から派生する形で作成すること.
     - (作業ブランチあり, worktreeあり)
       - 該当の worktree を再開する.
     - (作業ブランチあり, worktreeなし)
       - 該当のブランチから worktree を作成し、worktree に入る.

5. Issue 情報の取得と実装計画の決定
   - `gh issue view ${ISSUE_NUMBER} --comments` を使用して、Issue のタイトル、説明本文、すべてのコメントを取得・分析.
   - 本文・コメントに添付画像 (`https://github.com/user-attachments/assets/...` など) があれば、ダウンロードして Read ツールで確認する.
     - 保存先: `{worktreeパス}/.screenshots/issue-{ISSUE_NUMBER}/` (一時保存. コミットしない)
     - ダウンロード: `gh api {画像URL} > {保存先}/{連番}.png` (認証が必要なため curl ではなく `gh api` を使う)
     - 既に保存済みの画像は再ダウンロードしない.
   - 要求仕様を整理し、具体的な実装計画（タスク分解および実行手順）を決定する.

6. 実装
   - 実装計画に基づいてコードの変更・追加を行なう.
   - 実装完了後、適切に動作確認を実行して問題がないことを確認する.
   - エミュレータでの動作確認:
     - アプリ起動処理が遅いなどエミュレータ側の不具合が出た場合は、エミュレータを再起動して再度試すこと. それでも解決しない場合はスキップ.
   - 実装を確定
     - 当該ブランチのPRが既に作成済み: commit, push
     - 当該ブランチのPRが未作成: commit, push, PR作成

7. 終了処理
   - PRの作成/更新に成功した場合、Issue 本文の「対応まとめ」を更新する (後述の「対応まとめ」参照. スクリーンショットが worktree 内にあるため、worktree の破棄より先に行う)
   - worktree を抜ける: `cd {PROJECT_ROOT}`
   - PRの作成/更新に成功した場合
     - 添付画像の一時保存先を削除する: `git -C {worktreeパス} clean -fdx -- .screenshots` (未追跡ファイルが残ると worktree を破棄できないため. 対象は `.screenshots` に限定する)
     - worktree を破棄する: `git worktree remove {worktreeパス}`

進捗報告
- 下記に示す契機で、進捗状況を Issue へコメント投稿すること.
  - Claude が投稿するコメント (Issue / PR とも) は、本文の先頭を `🤖` で始めること (ユーザーのコメントと区別するため).
  - 使用コマンド: 
    - `gh issue comment $ISSUE_NUMBER --body "..."` 
    - `gh issue comment $ISSUE-NUMBER --attach "..."`
- 契機/内容:　
  - 作業開始時
   - Issueのステータスを `In Progress` に更新する
  - 実装計画開始時 / 作業対象ブランチ名を含めること
  - 実装計画決定時
  - 実装中(主要なフェーズや大きな変更の区切りごと)
  - UI変更を伴う場合、スクリーンショット等の画像を添付すること. 複数枚ある場合は、テーブル(最大3列)に組み込むこと. 
  - PR作成時 
    - PRのリンクを含めたコメントをすること.
  - 作業中断時/作業終了時
    - Issueのステータスを `In Review` に更新する

対応まとめ
- 改修を push するたび (PR の作成時・更新時とも) に、Issue 本文の末尾に次の形式でまとめを記載する.
  ```
  <!-- fix-issue:summary:start -->
  ## 🤖 対応まとめ

  ### PR
  - {PRのURL}

  ### 成果物
  - {最終成果物の説明}

  ### スクリーンショット
  | {画面名・状態} | {画面名・状態} |
  | --- | --- |
  | ![{説明}](./{ファイル名}.png) | ![{説明}](./{ファイル名}.png) |
  <!-- fix-issue:summary:end -->
  ```
- 記載内容
  - PR: この Issue の PR をすべて記載する.
  - 成果物: 完成した状態で何がどう動くかを、Issue だけ読んで分かるように簡潔に書く. 作業経過や修正履歴は書かない (それらはコメントに残す).
  - スクリーンショット: UI改修の場合のみ (それ以外は見出しごと省略). 最終版の画面を載せ、複数枚ある場合はテーブル (最大3列) にする. 撮影できなかった場合は、画像の代わりに理由を書く.
- 更新ルール
  - まとめは常に 1 つだけとし、既にあれば `start` 〜 `end` の範囲を最新の内容で置き換える (追記しない). なければ本文の末尾に追加する.
  - PR 全体の最終状態を書く. 今回の修正分だけの説明にしない.
  - 今回の改修で見た目が変わった画面は撮り直して差し替え、なくなった画面は削除する. 変わっていない画面は、既存の画像 URL をそのまま使う.
  - 範囲外の本文 (ユーザーの記述) は変更しない. ただし、以前の `/fix-issue` が範囲外に追記した PR のリンクは、まとめに移す.
- 更新手順
  1. 更新の直前に本文を取得する: `gh issue view {番号} --json body --jq .body`
  2. まとめを反映した本文全体を、リポジトリ外の一時ディレクトリにファイルとして作成する. 新しい画像も同じディレクトリに置き、本文からは `./{ファイル名}` で参照する.
  3. 反映する: `gh issue edit {番号} --body-file {ファイル} --attach {画像パス}` (`--attach` は新しい画像の枚数分. なければ省略. 本文の参照はアップロード先の URL に置き換わる)
  4. 本文を再取得し、ユーザーの記述が残っていること、`./` のままの画像参照がないことを確認する.

sub-issue がある場合の対応
- 以下、指定された Issue を「親Issue」、そのブランチを「親ブランチ」と呼ぶ.
- 例: #100 > #101, #102 の場合
  - #100 を `In Progress` に
  - #101 を `In Progress` に. 対応を進めて、完了したら `In Review` に.
  - #101 が Close されたら、#102 を進める.
  - #102 を `In Progress` に. 対応を進めて、完了したら `In Review` に.
  - #102 が Close され、すべての sub-issue が Close されたら、#100 を `In Review` に.

1. 親Issue のステータスを `In Progress` に更新する.
2. 親ブランチを用意する.
   - 命名規則・作成元は手順 4 と同じ (`feature/{親Issue番号}-{要約}`、`develop` 最新から派生). 既に存在すればそれを使う.
   - 親ブランチがリモートになければ push する (sub-issue の PR の base にするため).
   - 親ブランチ用の worktree は、親ブランチへ直接改修するとき (手順 4) だけ作る (`{PROJECT_ROOT}/.worktrees/feature-{親Issue番号}`). 改修を push したら破棄する.
3. 対応順を決める.
   - 親Issue の説明・コメント (`gh issue view ${ISSUE_NUMBER} --comments`) に対応順の記載があればそれに従う.
   - 記載がなければ番号の昇順.
   - 決めた対応順 (番号とタイトルの一覧) を親Issue にコメント投稿する (初回のみ).
4. 未対応コメントへの対応 (sub-issue の対応の前に毎回行う)
   - 親Issue のコメント (`gh issue view {親Issue番号} --comments`) と、親PR があればそのコメント・レビュー (`gh pr view {親PR番号} --comments`) を確認する.
   - `🤖` で始まる最後のコメントより後に投稿された、`🤖` で始まらないコメントを未対応コメントとする.
   - 未対応コメントの内容に応じて対応する.
     - 要改修 (まとまった改修・機能追加・不具合修正など):
       - 改修内容の Issue を作成し、親Issue の sub-issue として追加する.
         ```
         gh issue create --title "..." --body "..."   # 本文に元コメントへのリンクを含める
         gh api repos/{owner}/{repo}/issues/{親Issue番号}/sub_issues -X POST -F sub_issue_id=$(gh api repos/{owner}/{repo}/issues/{新Issue番号} --jq .id)
         ```
       - 追加した sub-issue の対応順は、コメントに指定があればそれに従い、なければ最後にする. 更新後の対応順を親Issue にコメント投稿する.
       - 追加した sub-issue は、以降の手順で通常の sub-issue として対応する.
     - 要改修 (軽微なもの: 全体の微調整、コンフリクト解消など):
       - 親ブランチの worktree で改修し、commit, push する (親PR があれば親PR に反映される). コンフリクト解消は `develop` を親ブランチにマージして行う.
       - 親Issue に「対応まとめ」が既にあれば、あわせて更新する.
     - 改修不要 (質問・確認など): 回答のみ行う.
   - 対応したら、各コメントへの対応内容 (作成した sub-issue / 改修コミット / 回答) を親Issue (親PR のコメントなら親PR) にコメント投稿する.
5. 対応順で最初の open な sub-issue を 1 つだけ進める (close 済みの sub-issue は飛ばす).
   - sub-issue のステータスは `gh issue view {番号} --json projectItems --jq '.projectItems[].status.name'` で確認する.
   - ステータスが `In Review` (= 対応完了、Close 待ち) の場合は、次の sub-issue には進まず終了する (下記「Close 待ちでの終了」参照).
   - それ以外 (`Todo` / `In Progress` 等) の場合は、sub-issue を `ISSUE_NUMBER` として手順 3 以降 (進捗報告・例外時の対応を含む) を実行する (手順 2 の親Issue の確認は行わない). ただし次の点を置き換える.
     - 作業ブランチは、親ブランチの最新 (`git fetch` 後の `origin/{親ブランチ}`) から派生する.
     - PR の base は親ブランチにする (例: `gh pr create --base feature/100-xxx`).
     - PR が作成済みの場合 (レビューで修正依頼があり `Todo` に戻された場合など) は、`gh pr view {PR番号} --comments` と未解決のレビューコメントも確認し、修正依頼に対応する.
   - sub-issue がさらに sub-issue を持つ場合は、その sub-issue を親Issue として同じ手順で再帰的に対応する.
   - sub-issue の PR 作成/更新が完了したら、親Issue に「#{sub-issue番号} 対応完了 (Close 待ち)」と PR のリンクをコメント投稿し、終了する (下記「Close 待ちでの終了」参照).
   - sub-issue の対応を完了できなかった場合は中断する. 親Issue のステータスは `In Progress` のまま、中断した sub-issue と理由を親Issue にコメント投稿する.
6. すべての sub-issue が Close されたら、親ブランチから `develop` への PR を作成し (作成済みなら不要)、親Issue の「対応まとめ」を更新し (PR は親PR と sub-issue の PR、成果物は全 sub-issue を統合した最終状態を書く)、親Issue のステータスを `In Review` に更新する. sub-issue の PR 一覧と親PR のリンクを親Issue にコメント投稿する.
- PR のマージは行わない (ユーザーが行う).

Close 待ちでの終了
- Close を待つための監視・ループ・待機はしない. その場で終了する.
- 終了時、ユーザーに次を伝える.
  - Close 待ちの sub-issue (番号・PR のリンク)
  - 「#{sub-issue番号} が Close されたら、再度 `/fix-issue {親Issue番号}` を実行すれば次の sub-issue から続行できる」
- 親Issue のステータスは `In Progress` のままにする.

例外・未完了時の対応
- エラーや不明点により処理を途中で完了できなかった場合は、発生した問題、現在の進捗状況、および中断理由を必ず `gh issue comment` で追記してください。
- エラーが発生した場合は、原文をコードブロック(インラインでない)で記述すること.

