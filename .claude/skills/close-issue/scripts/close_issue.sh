#!/usr/bin/env bash
#
# close_issue.sh - レビュー済み (status=Reviewed) の Issue の PR をマージして Issue を close する
#
# Usage:
#   close_issue.sh run [issue番号]
#                       対象 Issue をまとめて処理し、最後に結果一覧を出力
#                       (番号なし: ステータスが Reviewed の open な Issue すべて)
#   close_issue.sh conflict-start <PR番号>
#                       worktree で base をマージし、コンフリクトしたファイルの絶対パスを出力
#   close_issue.sh conflict-finish <PR番号> <解消方針>
#                       解消結果を検証して commit, push し、PR に解消方針をコメント
#   close_issue.sh conflict-abort <PR番号> <理由>
#                       解消を中止して元に戻し、Issue に理由をコメント
#
# 人の判断が必要でスキップした Issue は、Project のステータスを Reviewed から In Review に戻す.
# (次回の実行で進むもの (CI 実行中など) は Reviewed のままにする)
#
# Exit code: 0=完了 (スキップを含む) / 1=失敗 / 2=引数不正
#
# git config:
#   close-issue.check   コンフリクト解消後、push 前に worktree で実行する検証コマンド
#                       (未設定の場合は PR の CI に検証を任せる. CI もなければ検証せずに push する)
#
# 確認プロンプトは一切出さない. 条件を満たさない Issue はスキップし、残りの処理を続ける.

set -uo pipefail

export GH_PROMPT_DISABLED=1 GH_PAGER=cat GIT_TERMINAL_PROMPT=0 GIT_EDITOR=true GIT_PAGER=cat
exec </dev/null

TARGET_STATUS="Reviewed"
RETURN_STATUS="In Review"   # 人の判断が必要でスキップした Issue を戻すステータス
UNKNOWN_RETRY=5      # mergeable=UNKNOWN の再取得回数
UNKNOWN_INTERVAL=${CLOSE_ISSUE_INTERVAL:-3}

die()   { echo "⚠️ E: $*" >&2; exit 1; }
usage() { echo "⚠️ E: 引数不正: $*" >&2; exit 2; }
log()   { echo "$*" >&2; }

is_number() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }

# スキップ理由を設定して失敗を返す. KIND: human=人の判断が必要 / next=次回の実行で進む / conflict=要解消
KIND="" REASON=""
skip() { KIND=$1 REASON=$2; return 1; }

# コマンドを実行し、標準出力を OUT、標準エラーを ERR に入れる
OUT="" ERR=""
try() {
  local rc=0
  OUT=$("$@" 2>"$TMP/err") || rc=$?
  ERR=$(cat "$TMP/err")
  return "$rc"
}

code_block() { printf '\n\n```\n%s\n```' "$(printf '%s' "$1" | tail -n 30)"; }

init() {
  local common cmd
  for cmd in gh jq git; do
    command -v "$cmd" >/dev/null || die "$cmd が見つかりません"
  done
  TMP=$(mktemp -d) || die "一時ディレクトリを作成できません"
  trap 'rm -rf "$TMP"' EXIT
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) ||
    die "git リポジトリの中で実行してください"
  ROOT=$(dirname "$common")   # メインの worktree
  cd "$ROOT" || die "移動できません: $ROOT"
  try gh repo view --json nameWithOwner,mergeCommitAllowed || die "リポジトリ情報を取得できません: $ERR"
  REPO=$(jq -r .nameWithOwner <<<"$OUT")
  MERGE_FLAG=--squash
  [ "$(jq -r .mergeCommitAllowed <<<"$OUT")" = true ] && MERGE_FLAG=--merge
  return 0
}

worktree_path() { echo "$ROOT/.worktrees/feature-$1"; }

# ---------------------------------------------------------------- Issue コメント

# 最新のコメントが同じ内容 (第3引数があれば、それで始まる内容) なら投稿しない
comment_issue() {
  local issue=$1 body=$2 same=${3:-} last
  if try gh issue view "$issue" -R "$REPO" --json comments --jq '.comments[-1].body // ""'; then
    last=${OUT//$'\r'/}
    [ "$last" = "$body" ] && return 0
    [ -n "$same" ] && [[ "$last" == "$same"* ]] && return 0
  fi
  try gh issue comment "$issue" -R "$REPO" --body "$body" ||
    log "⚠️ #${issue} へのコメントに失敗: $ERR"
}

# Project のステータスが Reviewed の項目を In Review に戻す
return_status() {
  local issue=$1 items line item project field option
  try gh api graphql -F owner="${REPO%/*}" -F repo="${REPO#*/}" -F n="$issue" -f query='
    query($owner:String!,$repo:String!,$n:Int!){repository(owner:$owner,name:$repo){issue(number:$n){
      projectItems(first:20){nodes{
        id
        project{id field(name:"Status"){... on ProjectV2SingleSelectField{id options{id name}}}}
        fieldValueByName(name:"Status"){... on ProjectV2ItemFieldSingleSelectValue{name}}
      }}}}}' ||
    { log "⚠️ #${issue} のステータスを取得できません: $ERR"; return 0; }
  items=$(jq -r --arg from "$TARGET_STATUS" --arg to "$RETURN_STATUS" '
    .data.repository.issue.projectItems.nodes[]
    | select(.fieldValueByName.name == $from)
    | [.id, .project.id, .project.field.id, ((.project.field.options[] | select(.name == $to) | .id) // "")]
    | @tsv' <<<"$OUT")
  while IFS=$'\t' read -r item project field option; do
    [ -z "$item" ] && continue
    if [ -z "$option" ]; then
      log "⚠️ #${issue} の Project にステータス「${RETURN_STATUS}」がありません"
      continue
    fi
    try gh api graphql -f item="$item" -f project="$project" -f field="$field" -f option="$option" -f query='
      mutation($project:ID!,$item:ID!,$field:ID!,$option:String!){updateProjectV2ItemFieldValue(input:{
        projectId:$project,itemId:$item,fieldId:$field,value:{singleSelectOptionId:$option}}){projectV2Item{id}}}' ||
      log "⚠️ #${issue} のステータスを「${RETURN_STATUS}」に変更できません: $ERR"
  done <<<"$items"
}

comment_skip() {
  local head="🤖 \`/close-issue\` をスキップしました (人の判断が必要)

"
  comment_issue "$1" "$head$2" "${3:+$head$3}"
}

# ---------------------------------------------------------------- 対象の決定

# 親をたどった深さ (sub-issue を親より先に処理するため)
issue_depth() {
  local q='number' i
  for i in 1 2 3 4 5 6 7 8; do q="number parent{$q}"; done
  try gh api graphql -F owner="${REPO%/*}" -F repo="${REPO#*/}" -F n="$1" \
    -f query="query(\$owner:String!,\$repo:String!,\$n:Int!){repository(owner:\$owner,name:\$repo){issue(number:\$n){$q}}}" ||
    return 1
  jq '[.data.repository.issue | recurse(.parent // empty)] | length' <<<"$OUT"
}

# 対象の Issue 番号を処理順に出力
list_targets() {
  local numbers n depth
  if [ -n "$1" ]; then
    try gh issue view "$1" -R "$REPO" --json state,url,projectItems || die "#$1 を取得できません: $ERR"
    jq -e '.url | test("/issues/")' <<<"$OUT" >/dev/null || die "#$1 は Issue ではありません"
    [ "$(jq -r .state <<<"$OUT")" = OPEN ] || die "#$1 は open ではありません"
    jq -e --arg s "$TARGET_STATUS" 'any(.projectItems[]; .status.name == $s)' <<<"$OUT" >/dev/null ||
      die "#$1 のステータスが $TARGET_STATUS ではありません"
    echo "$1"
    return
  fi
  try gh issue list -R "$REPO" --state open --limit 200 --json number,projectItems ||
    die "Issue 一覧を取得できません: $ERR"
  numbers=$(jq -r --arg s "$TARGET_STATUS" \
    '.[] | select(any(.projectItems[]; .status.name == $s)) | .number' <<<"$OUT")
  for n in $numbers; do
    depth=$(issue_depth "$n") || die "#$n の親Issue を取得できません"
    printf '%s\t%s\n' "$depth" "$n"
  done | sort -k1,1nr -k2,2n | cut -f2
}

# ---------------------------------------------------------------- PR

# Issue の PR を番号の昇順で PRS に入れる.
# 対象は作業ブランチ feature/{番号}-* の PR のみ. 本文や 🤖 コメントにリンクがあるだけの PR は
# 別 Issue のものかもしれないのでマージせず、open なら人の判断に回す.
PRS=""
find_prs() {
  local issue=$1 linked n
  PRS=$(jq -r --arg p "feature/$issue-" \
    '[.[] | select((.headRefName | startswith($p)) and (.isCrossRepository | not)) | .number] | sort | .[]' \
    "$TMP/prs.json")

  try gh issue view "$issue" -R "$REPO" --json body,comments ||
    { skip next "Issue を取得できません: $ERR"; return 1; }
  linked=$(jq -r '.body, (.comments[].body | select(startswith("🤖")))' <<<"$OUT" |
    grep -oiE "github\.com/${REPO//./\\.}/pull/[0-9]+" | grep -oE '[0-9]+$' | sort -nu)
  for n in $linked; do
    grep -qx "$n" <<<"$PRS" && continue
    try gh pr view "$n" -R "$REPO" --json state --jq .state ||
      { skip next "PR #$n を取得できません: $ERR"; return 1; }
    [ "$OUT" = OPEN ] &&
      { skip human "Issue に記載された PR #$n が open ですが、ブランチ名が \`feature/$issue-*\` ではないため、この Issue の PR か判断できません."; return 1; }
  done
  [ -n "$PRS" ] || skip human "作業ブランチ \`feature/$issue-*\` の PR が見つかりません."
}

# CI の状態を pass / fail / pending / none で CHECKS に入れる
CHECKS=""
read_checks() {
  try gh pr checks "$1" -R "$REPO" --json bucket
  if [ -n "$OUT" ] && jq -e 'type == "array"' <<<"$OUT" >/dev/null 2>&1; then
    CHECKS=$(jq -r 'map(.bucket) |
      if length == 0 then "none"
      elif any(.[]; . == "fail" or . == "cancel") then "fail"
      elif any(.[]; . == "pending") then "pending"
      else "pass" end' <<<"$OUT")
  elif [[ "$ERR" == *"no checks reported"* ]]; then
    CHECKS=none
  else
    return 1
  fi
}

merge_pr() {
  local pr=$1 info mergeable i oid head
  for ((i = 0; ; i++)); do
    try gh pr view "$pr" -R "$REPO" --json state,mergeable,headRefName,headRefOid ||
      { skip next "PR #$pr を取得できません: $ERR"; return 1; }
    info=$OUT
    case $(jq -r .state <<<"$info") in
      MERGED) MERGED="$MERGED $pr"; return 0 ;;
      CLOSED) return 0 ;;   # マージせず閉じられた PR は対象外
    esac
    mergeable=$(jq -r .mergeable <<<"$info")
    [ "$mergeable" != UNKNOWN ] && break
    [ "$i" -ge "$UNKNOWN_RETRY" ] &&
      { skip next "PR #$pr のマージ可否を GitHub が判定中です."; return 1; }
    sleep "$UNKNOWN_INTERVAL"
  done

  read_checks "$pr" || { skip next "PR #$pr の CI 状態を取得できません: $ERR"; return 1; }

  if [ "$mergeable" = CONFLICTING ]; then
    skip conflict "PR #$pr"
    return 1
  fi
  case $CHECKS in
    fail)    skip human "PR #$pr の CI が失敗しています."; return 1 ;;
    pending) skip next "PR #$pr の CI が実行中です."; return 1 ;;
  esac

  # 確認した時点のコミットだけをマージする.
  # --delete-branch は worktree で使用中のブランチがあると失敗扱いになるため使わない
  oid=$(jq -r .headRefOid <<<"$info")
  try gh pr merge "$pr" -R "$REPO" "$MERGE_FLAG" --match-head-commit "$oid" ||
    { skip human "PR #$pr をマージできませんでした.$(code_block "$ERR")"; return 1; }
  try gh pr view "$pr" -R "$REPO" --json state --jq .state
  [ "$OUT" = MERGED ] || { skip next "PR #$pr はマージ待ちです (merge queue など)."; return 1; }
  MERGED="$MERGED $pr"
  log "  PR #$pr をマージ"

  head=$(jq -r .headRefName <<<"$info")
  delete_remote_branch "$head"
}

delete_remote_branch() {
  # このブランチを base にした open な PR があると、削除でその PR が閉じられてしまう
  try gh pr list -R "$REPO" --state open --base "$1" --json number --jq length
  if [ "$OUT" != 0 ]; then
    log "  ⚠️ リモートブランチ $1 は他の PR の base なので残します"
    return 0
  fi
  if ! try gh api -X DELETE "repos/$REPO/git/refs/heads/$1"; then
    # リポジトリ設定で自動削除済みの場合がある
    [[ "$ERR" == *"does not exist"* ]] || log "  ⚠️ リモートブランチ $1 を削除できません: $ERR"
  fi
  return 0
}

# worktree とローカルブランチを破棄する. 未コミット・未 push の変更があれば残す
cleanup_local() {
  local issue=$1 pr wt head oid tip
  wt=$(worktree_path "$issue")
  if [ -d "$wt" ]; then
    try git worktree remove "$wt" || log "  ⚠️ worktree を残します: $ERR"
  fi
  for pr in $MERGED; do
    try gh pr view "$pr" -R "$REPO" --json headRefName,headRefOid || continue
    head=$(jq -r .headRefName <<<"$OUT")
    oid=$(jq -r .headRefOid <<<"$OUT")
    tip=$(git rev-parse -q --verify "refs/heads/$head") || continue
    git cat-file -e "$oid" 2>/dev/null || git fetch -q origin "pull/$pr/head" 2>/dev/null
    if git merge-base --is-ancestor "$tip" "$oid" 2>/dev/null; then
      try git branch -D "$head" || log "  ⚠️ ローカルブランチ $head を残します: $ERR"
    else
      log "  ⚠️ ローカルブランチ $head は PR に含まれないコミットがあるので残します"
    fi
  done
}

# ---------------------------------------------------------------- run

MERGED=""
process_issue() {
  local issue=$1 open pr links=""
  MERGED="" KIND="" REASON=""

  try gh api "repos/$REPO/issues/$issue/sub_issues" --paginate \
    --jq '.[] | select(.state == "open") | "#\(.number)"' ||
    { skip next "sub-issue を取得できません: $ERR"; return 1; }
  open=$(tr '\n' ' ' <<<"$OUT")
  [ -n "$OUT" ] && { skip next "open な sub-issue が残っています: $open"; return 1; }

  find_prs "$issue" || return 1
  for pr in $PRS; do
    merge_pr "$pr" || return 1
  done
  [ -n "$MERGED" ] || { skip human "マージ済みの PR がありません (すべてマージせず閉じられています)."; return 1; }

  for pr in $MERGED; do
    links="$links
- https://github.com/$REPO/pull/$pr"
  done
  # PR の "Closes #N" で既に close されている場合もある
  try gh issue view "$issue" -R "$REPO" --json state --jq .state
  if [ "$OUT" != CLOSED ]; then
    try gh issue close "$issue" -R "$REPO" --reason completed ||
      { skip human "PR はマージ済みですが、Issue を close できませんでした.$(code_block "$ERR")"; return 1; }
  fi
  comment_issue "$issue" "🤖 PR をマージして close しました.
$links"
  cleanup_local "$issue"
}

cmd_run() {
  local arg=${1:-} targets n pr_list="" result=""
  [ $# -le 1 ] || usage "run [issue番号]"
  [ -z "$arg" ] || is_number "$arg" || usage "Issue 番号は数字で指定してください: $arg"
  init
  targets=$(list_targets "$arg") || exit 1
  [ -n "$targets" ] || { echo "対象なし: ステータスが $TARGET_STATUS の open な Issue はありません"; return 0; }

  try gh pr list -R "$REPO" --state all --limit 1000 --json number,headRefName,isCrossRepository ||
    die "PR 一覧を取得できません: $ERR"
  printf '%s' "$OUT" >"$TMP/prs.json"

  for n in $targets; do
    log "#$n"
    if process_issue "$n"; then
      pr_list=$(sed 's/^ //; s/\([0-9][0-9]*\)/#\1/g' <<<"$MERGED")
      result="${result}closed   #$n  PR $pr_list"$'\n'
      continue
    fi
    case $KIND in
      conflict) result="${result}conflict #$n  $REASON"$'\n' ;;
      human)
        comment_skip "$n" "$REASON"
        return_status "$n"
        result="${result}skipped  #$n  [人の判断が必要] $REASON"$'\n' ;;
      *) result="${result}skipped  #$n  [次回の実行で進む] $REASON"$'\n' ;;
    esac
  done
  echo "=== 結果 ==="
  printf '%s' "$result"
}

# ---------------------------------------------------------------- conflict

# PR 情報を PR_* に入れる
load_pr() {
  is_number "$1" || usage "PR 番号は数字で指定してください: $1"
  init
  PR=$1
  try gh pr view "$PR" -R "$REPO" --json state,mergeable,headRefName,headRefOid,baseRefName,isCrossRepository ||
    die "PR #$PR を取得できません: $ERR"
  PR_INFO=$OUT
  PR_HEAD=$(jq -r .headRefName <<<"$PR_INFO")
  PR_BASE=$(jq -r .baseRefName <<<"$PR_INFO")
  PR_OID=$(jq -r .headRefOid <<<"$PR_INFO")
  [[ "$PR_HEAD" =~ ^feature/([0-9]+)- ]] || die "作業ブランチの PR ではありません: $PR_HEAD"
  ISSUE=${BASH_REMATCH[1]}
  WT=$(worktree_path "$ISSUE")
}

# 解消作業中の印. 内容は worktree をこのスクリプトが作成したか (1/0) と、作業前のコミット
# (コンフリクトしたファイルの一覧は {印}.files に保存する)
marker() { echo "$(git -C "$WT" rev-parse --absolute-git-dir)/close-issue"; }

require_started() {
  [ -d "$WT" ] && [ -f "$(marker)" ] || die "PR #$PR は conflict-start されていません"
}

# 作業前の状態に戻し、自分で作成した worktree は破棄する
restore_worktree() {
  local m created oid
  m=$(marker)
  read -r created oid <"$m"
  git -C "$WT" reset -q --hard "$oid"
  rm -f "$m" "$m.files"
  finish_worktree "$created"
}

finish_worktree() {
  [ "$1" = 1 ] || return 0
  try git worktree remove "$WT" || log "⚠️ worktree を残します: $ERR"
}

# 自動解消をあきらめて Issue にコメントする
# (理由の文面は実行ごとに変わるので、同じ PR の解消失敗が最新のコメントなら重ねて投稿しない)
give_up() {
  local head="PR #$PR のコンフリクトを自動解消できませんでした."
  comment_skip "$ISSUE" "$head

$1" "$head"
  return_status "$ISSUE"
  echo "skipped  #$ISSUE  [人の判断が必要] PR #$PR: $1"
}

cmd_conflict_start() {
  [ $# -eq 1 ] || usage "conflict-start <PR番号>"
  local created=0 files f
  load_pr "$1"
  [ "$(jq -r .state <<<"$PR_INFO")" = OPEN ] || die "PR #$PR は open ではありません"
  [ "$(jq -r .isCrossRepository <<<"$PR_INFO")" = false ] || die "PR #$PR は fork からの PR です"
  [ "$(jq -r .mergeable <<<"$PR_INFO")" = CONFLICTING ] || die "PR #$PR はコンフリクトしていません"
  try git fetch -q origin "+refs/heads/$PR_HEAD:refs/remotes/origin/$PR_HEAD" \
    "+refs/heads/$PR_BASE:refs/remotes/origin/$PR_BASE" || die "fetch に失敗: $ERR"

  # 前回の解消が途中で終わっていれば、やり直す
  [ -d "$WT" ] && [ -f "$(marker)" ] && restore_worktree

  if [ ! -d "$WT" ]; then
    git worktree prune
    if git show-ref -q --verify "refs/heads/$PR_HEAD"; then
      try git worktree add -q "$WT" "$PR_HEAD"
    else
      try git worktree add -q --track -b "$PR_HEAD" "$WT" "origin/$PR_HEAD"
    fi || { give_up "worktree を作成できません.$(code_block "$ERR")"; exit 1; }
    created=1
  fi
  if [ "$(git -C "$WT" symbolic-ref -q --short HEAD)" != "$PR_HEAD" ] ||
    [ -n "$(git -C "$WT" status --porcelain)" ] ||
    ! git -C "$WT" merge -q --ff-only "origin/$PR_HEAD" >/dev/null 2>&1 ||
    [ "$(git -C "$WT" rev-parse HEAD)" != "$PR_OID" ]; then
    finish_worktree "$created"
    give_up "worktree \`.worktrees/feature-$ISSUE\` またはローカルブランチ \`$PR_HEAD\` に、未コミット・未 push の変更があります."
    exit 1
  fi
  echo "$created $PR_OID" >"$(marker)"

  try git -C "$WT" merge --no-ff --no-commit "origin/$PR_BASE"
  files=$(git -C "$WT" -c core.quotePath=false diff --name-only --diff-filter=U)
  if [ -z "$files" ] && ! git -C "$WT" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    restore_worktree
    give_up "base をマージできません.$(code_block "$ERR")"
    exit 1
  fi
  printf '%s\n' "$files" >"$(marker).files"
  # マーカーのないコンフリクト (削除と変更の衝突・バイナリなど) は編集では解消できない
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if ! grep -q '^<<<<<<< ' "$WT/$f" 2>/dev/null; then
      restore_worktree
      give_up "\`$f\` は編集で解消できないコンフリクトです (削除と変更の衝突・バイナリなど)."
      exit 1
    fi
  done <<<"$files"

  echo "Issue: #$ISSUE / PR: #$PR ($PR_HEAD <- $PR_BASE)"
  echo "worktree: $WT"
  echo "コンフリクト:"
  while IFS= read -r f; do [ -n "$f" ] && echo "$WT/$f"; done <<<"$files"
  echo
  echo "--- PR"
  gh pr view "$PR" -R "$REPO" --json title,body --jq '.title, .body'
  echo "--- Issue"
  gh issue view "$ISSUE" -R "$REPO" --json title,body --jq '.title, .body'
  echo "--- base 側の変更"
  git -C "$WT" log --oneline -n 30 "HEAD..origin/$PR_BASE"
}

cmd_conflict_finish() {
  [ $# -eq 2 ] && [ -n "$2" ] || usage "conflict-finish <PR番号> <解消方針>"
  local summary=$2 files f check created oid verify
  load_pr "$1"
  require_started
  git -C "$WT" rev-parse -q --verify MERGE_HEAD >/dev/null || die "マージ中ではありません: $WT"
  read -r created oid <"$(marker)"

  files=$(cat "$(marker).files")
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if grep -nE '^(<<<<<<<|>>>>>>>)( |$)' "$WT/$f" >&2; then
      die "コンフリクトマーカーが残っています: $WT/$f"
    fi
  done <<<"$files"

  try git -C "$WT" add -A || die "git add に失敗: $ERR"
  if check=$(git config close-issue.check); then
    log "検証: $check"
    if ! (cd "$WT" && bash -c "$check") >"$TMP/check" 2>&1; then
      tail -n 60 "$TMP/check" >&2
      die "検証に失敗しました. push していません"
    fi
    verify="検証: \`$check\` が成功"
  elif read_checks "$PR" && [ "$CHECKS" != none ]; then
    verify="検証: PR の CI (マージは CI の成功後)"
  else
    verify="⚠️ 検証なし (CI も \`git config close-issue.check\` もないため、ビルド・テストをせずに push しました)"
    log "$verify"
  fi
  if ! try git -C "$WT" commit -q -m "🔀 merge $PR_BASE into $PR_HEAD"; then
    die "commit に失敗: $ERR"
  fi
  if ! try git -C "$WT" push -q origin "HEAD:refs/heads/$PR_HEAD"; then
    f=$ERR
    restore_worktree
    give_up "push に失敗しました.$(code_block "$f")"
    exit 1
  fi
  f=$(marker)
  rm -f "$f" "$f.files"
  finish_worktree "$created"

  files=$(sed '/^$/d; s/.*/- `&`/' <<<"$files")
  try gh pr comment "$PR" -R "$REPO" --body "🤖 \`$PR_BASE\` とのコンフリクトを解消しました.

$files

$summary

$verify" || log "⚠️ PR #$PR へのコメントに失敗: $ERR"
  echo "skipped  #$ISSUE  [次回の実行で進む] PR #$PR のコンフリクトを解消して push しました"
}

cmd_conflict_abort() {
  [ $# -eq 2 ] && [ -n "$2" ] || usage "conflict-abort <PR番号> <理由>"
  load_pr "$1"
  require_started
  restore_worktree
  give_up "$2"
}

# ---------------------------------------------------------------- main

cmd=${1:-}
[ $# -gt 0 ] && shift
case $cmd in
  run)             cmd_run "$@" ;;
  conflict-start)  cmd_conflict_start "$@" ;;
  conflict-finish) cmd_conflict_finish "$@" ;;
  conflict-abort)  cmd_conflict_abort "$@" ;;
  *) usage "close_issue.sh <run|conflict-start|conflict-finish|conflict-abort>" ;;
esac
