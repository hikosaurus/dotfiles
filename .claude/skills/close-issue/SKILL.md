---
description: "レビュー済み (status=Reviewed) の Issue の PR をマージして Issue を close (非対話実行向け)"
argument-hint: "[issue番号]"
---

Project のステータスが `Reviewed` の Issue を対象に、その Issue で追加した PR をマージして Issue を close する.
非対話セッション (例: `claude -p "/close-issue"`) で実行する前提で、以下の手順に厳格に従って実行すること.

承認について
- このスキルの実行をもって、ユーザーは「手順の条件を満たす PR のマージ」と「Issue の close」を承認済みである.
- 条件を満たす場合は、確認を求めずに PR をマージして Issue を close すること. 選択肢の提示 (「PR をマージして close」「Issue だけ close」など) や `AskUserQuestion` による確認はしない.
- PR を未マージのまま Issue だけを close することはしない.

非対話実行のルール (対話セッションで実行された場合も同じルールに従う)
- ユーザーに質問・確認をしない. 判断できない場合はその Issue をスキップし、理由を Issue にコメントして次へ進む.
- 待機・監視・ループはしない (CI 完了待ちなど). 待つ必要がある場合はスキップし、次回の実行に任せる.
- 実行が拒否されたコマンドがあった場合は、回避策を探さずにその Issue をスキップし、拒否されたコマンドを結果に記録する.
- 1 つの Issue で失敗しても、残りの Issue の処理は続ける.
- 経過はユーザーが見ていないので、結果は Issue / PR へのコメントと最後の報告に残す.

1. 対象 Issue の決定
   - `$ARGUMENTS` が数字の場合: その Issue のみを対象とする. ステータスが `Reviewed` でなければ、その旨を報告して終了.
   - `$ARGUMENTS` が未指定の場合: ステータスが `Reviewed` の open な Issue をすべて対象とする.
     ```
     gh issue list --state open --limit 200 --json number,title,projectItems \
       --jq '.[] | select(any(.projectItems[]; .status.name == "Reviewed")) | "\(.number)\t\(.title)"'
     ```
   - `$ARGUMENTS` がそれ以外の場合: 引数不正のエラーを報告して終了.
   - 対象がなければ、その旨を報告して終了.
   - 対象が複数ある場合は、sub-issue を親Issue より先に、それ以外は番号の昇順で処理する.

2. 各 Issue の事前確認 (満たさない Issue はスキップする)
   - open な sub-issue が残っていないこと.
     ```
     gh api repos/{owner}/{repo}/issues/{番号}/sub_issues --paginate --jq '.[] | select(.state == "open") | .number'
     ```
   - Issue で追加した PR を特定する.
     - Issue の本文・コメント (`gh issue view {番号} --comments`) に記載された PR のリンクを集める (`/fix-issue` が PR 作成時に追記・コメントしたもの).
     - 記載がない場合は、作業ブランチ命名規則 `feature/{番号}-*` の PR を探す.
       ```
       gh pr list --state all --json number,state,headRefName,baseRefName \
         --jq '.[] | select(.headRefName | startswith("feature/{番号}-"))'
       ```
     - 集めた PR のうち open なものをマージ対象とする (マージ済みのものは対象外).
     - PR が 1 つも見つからない場合はスキップする.

3. 各 PR のマージ (マージ対象の PR が複数ある場合は番号の昇順に行う)
   1. 状態の確認: `gh pr view {PR番号} --json mergeable,mergeStateStatus,baseRefName,headRefName`
      - `mergeable` が `UNKNOWN` の場合: GitHub が判定中なので、この Issue をスキップする.
   2. コンフリクトの解消 (`mergeable` が `CONFLICTING` の場合のみ)
      - head ブランチの worktree を用意する (`{PROJECT_ROOT}/.worktrees/feature-{番号}`. 既にあれば使い、なければ作成する).
      - `git fetch` し、`origin/{baseRefName}` を head ブランチにマージする. rebase や force push はしない.
      - コンフリクトを解消する. 両方の変更の意図を Issue・PR の内容から読み取り、どちらの変更も失われないように解消すること.
        - 意図が判断できない / 仕様の判断が必要な場合は、`git merge --abort` してこの Issue をスキップする.
      - プロジェクトのビルド・静的解析・テストを実行して問題がないことを確認する. 失敗した場合は push せずにスキップする.
      - commit, push し、解消した内容 (ファイルと解消方針) を PR にコメント投稿する.
      - push により CI が再実行されるため、この PR のマージは次回の実行に任せて、この Issue をスキップする.
   3. CI の確認: `gh pr checks {PR番号}`
      - 失敗しているチェックがある場合: スキップする.
      - 実行中のチェックがある場合: スキップする.
   4. マージ: `gh pr merge {PR番号} --merge --delete-branch`
      - リポジトリで merge commit が許可されていない場合は `--squash` を使う.
      - マージに失敗した場合 (ブランチ保護など) はスキップする.
   - 1 つでもマージできなかった PR がある場合は、残りの PR はマージせず、Issue も close しない.

4. Issue の close と後片付け (Issue で追加した PR がすべてマージ済みになった場合のみ)
   - Issue を close する: `gh issue close {番号} --reason completed --comment "🤖 ..."` (コメントにマージした PR のリンクを含める)
   - worktree `{PROJECT_ROOT}/.worktrees/feature-{番号}` が存在すれば破棄し、ローカルの作業ブランチも削除する.

5. スキップした Issue へのコメント
   - スキップした理由を Issue にコメント投稿する. 内容は、理由・対象 PR・必要な対応 (人の判断が必要か、次回の実行で進むか).
   - ただし、CI 実行中・`mergeable` 判定中・コンフリクト解消の push 直後など、次回の実行で自然に進むものはコメントしない.
   - 前回の実行と同じ理由のコメントが既に最新にある場合は、重複して投稿しない.

6. 最後の報告
   - 最後の出力として、Issue ごとに結果を一覧で出力する.
     - `closed`: マージした PR と close した Issue
     - `skipped`: スキップした理由 (人の判断が必要 / 次回の実行で進む のどちらかを明記)

注意事項
- Claude が投稿するコメント (Issue / PR とも) は、本文の先頭を `🤖` で始めること.
- エラーが発生した場合は、原文をコードブロック (インラインでない) で記述すること.
