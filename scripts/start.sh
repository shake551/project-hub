#!/bin/bash
#
# Project Hub - マルチリポジトリエージェント起動スクリプト
#
# 使い方:
#   ./scripts/start.sh                    # エージェント起動（リポジトリ選択）
#   ./scripts/start.sh --all              # 全リポジトリ起動（選択スキップ）
#   ./scripts/start.sh --dry-run          # 設定確認のみ
#   ./scripts/start.sh --agent codex      # Codex CLIで起動
#

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# プロジェクトディレクトリ（最初のディレクトリ引数、環境変数、またはスクリプトの親）
HUB_DIR=""
for arg in "$@"; do
    if [ -d "$arg" ]; then
        HUB_DIR="$arg"
        break
    fi
done
if [ -z "$HUB_DIR" ]; then
    if [ -n "$PROJECT_DIR" ]; then
        HUB_DIR="$PROJECT_DIR"
    else
        HUB_DIR="$(dirname "$SCRIPT_DIR")"
    fi
fi

CONFIG_FILE="$HUB_DIR/hub.yaml"

# 色付き出力
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# 依存チェック
check_dependencies() {
    local missing=()

    if ! command -v tmux &> /dev/null; then
        missing+=("tmux")
    fi

    if ! command -v yq &> /dev/null; then
        missing+=("yq")
    fi

    # 選択されたCLIのみチェック
    if [ "$AGENT_CLI" = "codex" ]; then
        if ! command -v codex &> /dev/null; then
            missing+=("codex (OpenAI Codex CLI)")
        fi
    else
        if ! command -v claude &> /dev/null; then
            missing+=("claude (Claude Code CLI)")
        fi
    fi

    if [ ${#missing[@]} -ne 0 ]; then
        log_error "以下のツールがインストールされていません:"
        for tool in "${missing[@]}"; do
            echo "  - $tool"
        done
        echo ""
        echo "インストール方法:"
        echo "  brew install tmux yq"
        if [ "$AGENT_CLI" = "codex" ]; then
            echo "  Codex CLI: npm install -g @openai/codex"
        else
            echo "  Claude Code: https://claude.ai/code"
        fi
        exit 1
    fi
}

# 設定ファイル読み込み
parse_config() {
    if [ ! -f "$CONFIG_FILE" ]; then
        log_error "設定ファイルが見つかりません: $CONFIG_FILE"
        exit 1
    fi

    PROJECT_NAME=$(yq '.project.name' "$CONFIG_FILE")
    SESSION_NAME=$(yq '.tmux.session_name // "project-hub"' "$CONFIG_FILE")
    LAYOUT=$(yq '.tmux.layout // "tiled"' "$CONFIG_FILE")

    # エージェントCLI設定（--agentフラグで未指定の場合のみhub.yamlから読む）
    if [ -z "$AGENT_CLI" ]; then
        AGENT_CLI=$(yq '.agent.cli // "claude"' "$CONFIG_FILE")
    fi

    # リポジトリ一覧を取得
    REPOS=($(yq '.repos | keys | .[]' "$CONFIG_FILE"))

    log_info "プロジェクト: $PROJECT_NAME"
    log_info "セッション名: $SESSION_NAME"
    log_info "リポジトリ数: ${#REPOS[@]}"
}

# リポジトリパスを解決
resolve_repo_path() {
    local repo_name=$1
    local relative_path=$(yq ".repos.$repo_name.path" "$CONFIG_FILE")
    local absolute_path=$(cd "$HUB_DIR" && cd "$relative_path" 2>/dev/null && pwd)

    if [ -z "$absolute_path" ] || [ ! -d "$absolute_path" ]; then
        log_error "リポジトリパスが見つかりません: $relative_path (repo: $repo_name)"
        return 1
    fi

    echo "$absolute_path"
}

# 各リポジトリ用のCLAUDE.mdを生成（一時的に）
generate_repo_context() {
    local repo_name=$1
    local repo_path=$2

    local role=$(yq ".repos.$repo_name.role" "$CONFIG_FILE")
    local context=$(yq ".repos.$repo_name.context" "$CONFIG_FILE")
    local tech_stack=$(yq ".repos.$repo_name.tech_stack | .[]?" "$CONFIG_FILE" | tr '\n' ', ' | sed 's/, $//')

    # 既存のCLAUDE.mdがあれば追記用のコンテキストを生成
    local hub_context="
## Project Hub Context

このリポジトリは **$PROJECT_NAME** プロジェクトの一部です。

- **役割**: $role
- **技術スタック**: $tech_stack

$context

### 共有ドキュメント
プロジェクト全体の仕様は以下を参照:
- $HUB_DIR/docs/api-spec.md
- $HUB_DIR/docs/decisions.md

### タスク管理
現在のタスク状況: $HUB_DIR/.tasks/current.md

タスク完了時は上記ファイルを更新してください。
"

    echo "$hub_context"
}

# リポジトリ選択（対話的TUI）
select_repos() {
    if [ ${#REPOS[@]} -le 1 ]; then
        return  # 1個以下なら選択不要
    fi

    local count=${#REPOS[@]}

    # 選択状態（全てON）とカーソル位置
    local selected=()
    for ((i=0; i<count; i++)); do
        selected[$i]=1
    done
    local cursor=0

    # パスを事前に解決してキャッシュ
    local paths=()
    for ((i=0; i<count; i++)); do
        paths[$i]=$(resolve_repo_path "${REPOS[$i]}" 2>/dev/null || echo "?")
    done

    # 描画関数
    draw_list() {
        for ((i=0; i<count; i++)); do
            local check=" "
            [ "${selected[$i]}" -eq 1 ] && check="✔"

            local pointer="  "
            [ "$i" -eq "$cursor" ] && pointer="❯ "

            local color="$NC"
            [ "$i" -eq "$cursor" ] && color="$BLUE"

            printf "${pointer}${color}[${check}] ${REPOS[$i]}${NC}  ${YELLOW}${paths[$i]}${NC}\n"
        done
        printf "\n"
        printf "  ${BLUE}↑↓${NC} 移動  ${BLUE}Space${NC} 選択  ${BLUE}a${NC} 全選択  ${BLUE}Enter${NC} 決定\n"
    }

    # 描画を消す行数
    local total_lines=$((count + 2))

    # カーソル非表示
    printf "\033[?25l"

    # 終了時にカーソルを復元
    trap 'printf "\033[?25h"' RETURN

    echo ""
    echo "=== 起動するリポジトリを選択 ==="
    echo ""
    draw_list

    while true; do
        # キー入力を1文字読む
        IFS= read -rsn1 key

        case "$key" in
            # Enter
            "")
                break
                ;;
            # Space
            " ")
                if [ "${selected[$cursor]}" -eq 1 ]; then
                    selected[$cursor]=0
                else
                    selected[$cursor]=1
                fi
                ;;
            # a/A: 全選択トグル
            a|A)
                # 全てONならOFFに、そうでなければ全ONに
                local all_on=1
                for ((i=0; i<count; i++)); do
                    [ "${selected[$i]}" -eq 0 ] && all_on=0
                done
                local new_val=1
                [ "$all_on" -eq 1 ] && new_val=0
                for ((i=0; i<count; i++)); do
                    selected[$i]=$new_val
                done
                ;;
            # エスケープシーケンス（矢印キー）
            $'\x1b')
                read -rsn1 seq1
                read -rsn1 seq2
                case "$seq2" in
                    A)  # 上
                        cursor=$(( (cursor - 1 + count) % count ))
                        ;;
                    B)  # 下
                        cursor=$(( (cursor + 1) % count ))
                        ;;
                esac
                ;;
            # j/k: vim風移動
            j)
                cursor=$(( (cursor + 1) % count ))
                ;;
            k)
                cursor=$(( (cursor - 1 + count) % count ))
                ;;
        esac

        # 再描画（前の表示を消してから）
        for ((i=0; i<total_lines; i++)); do
            printf "\033[A\033[2K"
        done
        draw_list
    done

    # カーソル復元
    printf "\033[?25h"

    # 選択されたrepoだけでREPOSを再構築
    local new_repos=()
    for ((i=0; i<count; i++)); do
        if [ "${selected[$i]}" -eq 1 ]; then
            new_repos+=("${REPOS[$i]}")
        fi
    done

    if [ ${#new_repos[@]} -eq 0 ]; then
        log_error "リポジトリが1つも選択されていません"
        exit 1
    fi

    REPOS=("${new_repos[@]}")
    echo ""
    log_info "起動リポジトリ: ${REPOS[*]}"
    echo ""
}

# tmuxセッション起動
# レイアウト: 左=orchestrator(全高), 右=workerを複数列で縦積み
#   端末高さに応じて1列あたりの最大行数を決め、溢れたら次の列へ
#
#   例(端末高50行, max_per_col=6, 16ワーカー):
#   | orch | w1  | w7  | w13 |
#   |      | w2  | w8  | w14 |
#   |      | w3  | w9  | w15 |
#   |      | w4  | w10 | w16 |
#   |      | w5  | w11 |     |
#   |      | w6  | w12 |     |
start_tmux_session() {
    if tmux has-session -t "$SESSION_NAME" 2>/dev/null; then
        log_warn "既存のセッション '$SESSION_NAME' を終了します"
        tmux kill-session -t "$SESSION_NAME"
    fi

    # 実際の端末サイズを取得（デタッチセッションはデフォルト80x24になるため必須）
    local term_width term_height
    term_width=$(tput cols 2>/dev/null || echo 220)
    term_height=$(tput lines 2>/dev/null || echo 50)

    log_info "tmuxセッションを作成: $SESSION_NAME (${term_width}×${term_height})"
    tmux new-session -d -s "$SESSION_NAME" -n "all" -c "$HUB_DIR" \
        -x "$term_width" -y "$term_height"
    tmux set-option -t "$SESSION_NAME" pane-border-status top
    tmux set-option -t "$SESSION_NAME" pane-border-format " #[fg=cyan,bold]#{pane_index}#[default] #{@role} "

    if [ "$AGENT_CLI" = "codex" ]; then
        ORCHESTRATOR_CMD="codex"
        WORKER_CMD="codex --full-auto"
    else
        ORCHESTRATOR_CMD="claude"
        WORKER_CMD="claude --dangerously-skip-permissions"
    fi

    # orch の pane_id を取得（インデックスは後で変化するが pane_id は永続）
    local orch_id
    orch_id=$(tmux display-message -p -t "$SESSION_NAME:all.0" '#{pane_id}')
    log_info "エージェント起動: orchestrator ($HUB_DIR) [許可プロンプトあり] (CLI: $AGENT_CLI)"
    tmux set-option -p -t "${orch_id}" @role "🎯 orchestrator"
    tmux send-keys -t "${orch_id}" "$ORCHESTRATOR_CMD" Enter

    # 端末サイズから列数と行数を計算
    local worker_count=${#REPOS[@]}
    local min_pane_height=4   # ボーダー込み最小高さ（コンテンツ3行）
    local min_col_width=12    # 最小列幅
    local max_per_col=$(( (term_height - 1) / min_pane_height ))
    [ "$max_per_col" -lt 1 ] && max_per_col=1
    local num_cols=$(( (worker_count + max_per_col - 1) / max_per_col ))

    # 幅制約: 全列（orch+worker列）が min_col_width 以上になるよう列数を制限
    local max_cols_by_width=$(( (term_width - min_col_width) / (min_col_width + 1) ))
    [ "$max_cols_by_width" -lt 1 ] && max_cols_by_width=1
    if [ "$num_cols" -gt "$max_cols_by_width" ]; then
        num_cols=$max_cols_by_width
        max_per_col=$(( (worker_count + num_cols - 1) / num_cols ))
    fi

    log_info "レイアウト: ${num_cols}列 × 最大${max_per_col}行/列 (端末: ${term_width}×${term_height})"

    # 幅計算: orch が 1/(num_cols+1) 程度、各 worker 列が均等
    local orch_width=$(( term_width / (num_cols + 1) ))
    [ "$orch_width" -lt "$min_col_width" ] && orch_width=$min_col_width
    local total_worker_width=$(( term_width - orch_width - 1 ))
    local worker_col_width=$(( total_worker_width / num_cols ))
    [ "$worker_col_width" -lt "$min_col_width" ] && worker_col_width=$min_col_width

    log_info "幅配分: orch=${orch_width}列, worker列=${worker_col_width}列×${num_cols}"

    # ステップ1: 全カラムの先頭ペインを -h で作成（pane_id で追跡）
    # pane_id は縦分割でペインが追加されても変化しない永続ID
    # col=k の new_col_width = total_worker_width - k*(worker_col_width+1)
    #   col=0 → 全ワーカー幅を orch から分離
    #   col=k → 前カラムを worker_col_width に切り離し、残りを新カラムへ
    local col_top_ids=()
    local prev_h_id="${orch_id}"  # 次に水平分割するペインの pane_id

    for ((col=0; col<num_cols; col++)); do
        local first_repo_idx=$(( col * max_per_col ))
        local first_repo_path
        first_repo_path=$(resolve_repo_path "${REPOS[$first_repo_idx]}") || continue
        local new_col_width=$(( total_worker_width - col * (worker_col_width + 1) ))
        [ "$new_col_width" -lt "$min_col_width" ] && new_col_width=$min_col_width
        local new_id
        new_id=$(tmux split-window -h -l "$new_col_width" \
            -t "${prev_h_id}" \
            -c "$first_repo_path" -P -F '#{pane_id}')
        col_top_ids[$col]=$new_id
        prev_h_id=$new_id
    done

    # ステップ2: 各カラムにワーカーを -v で縦積み（pane_id で安定参照）
    # pane_index はペイン挿入で変化するが pane_id は変化しないため必ず正しいペインを指す
    local worker_panes=()
    local worker_names=()

    for ((col=0; col<num_cols; col++)); do
        local col_top_id=${col_top_ids[$col]}
        [ -z "$col_top_id" ] && continue
        local last_v_id=$col_top_id

        local col_start=$(( col * max_per_col ))
        local col_end=$(( col_start + max_per_col ))
        [ "$col_end" -gt "$worker_count" ] && col_end=$worker_count
        local workers_this_col=$(( col_end - col_start ))

        for ((row=0; row<workers_this_col; row++)); do
            local repo_idx=$(( col_start + row ))
            local repo_name="${REPOS[$repo_idx]}"
            local repo_path
            repo_path=$(resolve_repo_path "$repo_name") || continue

            local target_id
            if [ "$row" -eq 0 ]; then
                target_id=$col_top_id
            else
                local new_height=$(( term_height * (workers_this_col - row) / workers_this_col ))
                [ "$new_height" -lt 2 ] && new_height=2
                target_id=$(tmux split-window -v -l "$new_height" \
                    -t "${last_v_id}" \
                    -c "$repo_path" -P -F '#{pane_id}')
                last_v_id=$target_id
            fi

            log_info "エージェント起動: $repo_name [${target_id}] [自動承認]"
            tmux set-option -p -t "${target_id}" @role "📦 $repo_name"
            tmux send-keys -t "${target_id}" "$WORKER_CMD" Enter

            worker_panes+=("$target_id")
            worker_names+=("$repo_name")

            sleep 1
        done
    done

    tmux select-pane -t "${orch_id}"

    log_info "$AGENT_CLI 起動を待機中..."
    sleep 5

    for ((i=0; i<${#worker_panes[@]}; i++)); do
        local target_id=${worker_panes[$i]}
        local repo_name=${worker_names[$i]}
        local init_msg
        if [ "$AGENT_CLI" = "codex" ]; then
            init_msg="${repo_name}担当。報告はtmuxで: tmux send-keys -t ${SESSION_NAME}:all.0 '【受領】${repo_name}: 内容'; tmux send-keys -t ${SESSION_NAME}:all.0 Enter"
        else
            init_msg="${repo_name}担当。報告は /report 受領 または /report 完了 で。"
        fi
        tmux send-keys -t "${target_id}" "$init_msg"
        sleep 0.2
        tmux send-keys -t "${target_id}" Enter
        sleep 0.5
    done

    log_success "全エージェントを起動しました"
    echo ""
    echo "=== ペイン配置 ==="
    echo "  ${orch_id}: orchestrator (指示役)"
    local pane_map="現在のペイン配置: "
    for ((i=0; i<${#worker_panes[@]}; i++)); do
        echo "  ${worker_panes[$i]}: ${worker_names[$i]}"
        pane_map="${pane_map}${worker_panes[$i]}=${worker_names[$i]} "
    done
    echo ""
    echo "セッションにアタッチ: tmux attach -t $SESSION_NAME"
    echo "ペイン切り替え: Ctrl+B → q (番号表示) → 番号キー"
    echo ""

    tmux send-keys -t "${orch_id}" "${pane_map}。指示は tmux send-keys -t SESSION:all.%ID で送信。"
    sleep 0.2
    tmux send-keys -t "$SESSION_NAME:all.0" Enter
}

# 稼働中のリポジトリ一覧を取得（@role ユーザー変数から）
get_running_repos() {
    local panes
    panes=$(tmux list-panes -t "$SESSION_NAME:all" -F '#{@role}' 2>/dev/null) || return 1
    local running=()
    while IFS= read -r role; do
        # "📦 repo_name" から repo_name を抽出
        if [[ "$role" == 📦* ]]; then
            local name="${role#📦 }"
            running+=("$name")
        fi
    done <<< "$panes"
    echo "${running[@]}"
}

# 未起動リポジトリ選択TUI（デフォルトOFF）
select_repos_to_add() {
    local candidates=("$@")
    local count=${#candidates[@]}

    if [ "$count" -eq 0 ]; then
        log_warn "追加可能なリポジトリがありません（全て起動済み）"
        exit 0
    fi

    if [ "$count" -eq 1 ]; then
        REPOS_TO_ADD=("${candidates[0]}")
        log_info "追加リポジトリ: ${REPOS_TO_ADD[*]}"
        return
    fi

    # 選択状態（全てOFF）とカーソル位置
    local selected=()
    for ((i=0; i<count; i++)); do
        selected[$i]=0
    done
    local cursor=0

    # パスを事前に解決してキャッシュ
    local paths=()
    for ((i=0; i<count; i++)); do
        paths[$i]=$(resolve_repo_path "${candidates[$i]}" 2>/dev/null || echo "?")
    done

    # 描画関数
    draw_list() {
        for ((i=0; i<count; i++)); do
            local check=" "
            [ "${selected[$i]}" -eq 1 ] && check="✔"

            local pointer="  "
            [ "$i" -eq "$cursor" ] && pointer="❯ "

            local color="$NC"
            [ "$i" -eq "$cursor" ] && color="$BLUE"

            printf "${pointer}${color}[${check}] ${candidates[$i]}${NC}  ${YELLOW}${paths[$i]}${NC}\n"
        done
        printf "\n"
        printf "  ${BLUE}↑↓${NC} 移動  ${BLUE}Space${NC} 選択  ${BLUE}a${NC} 全選択  ${BLUE}Enter${NC} 決定\n"
    }

    local total_lines=$((count + 2))

    printf "\033[?25l"
    trap 'printf "\033[?25h"' RETURN

    echo ""
    echo "=== 追加するリポジトリを選択 ==="
    echo ""
    draw_list

    while true; do
        IFS= read -rsn1 key

        case "$key" in
            "")
                break
                ;;
            " ")
                if [ "${selected[$cursor]}" -eq 1 ]; then
                    selected[$cursor]=0
                else
                    selected[$cursor]=1
                fi
                ;;
            a|A)
                local all_on=1
                for ((i=0; i<count; i++)); do
                    [ "${selected[$i]}" -eq 0 ] && all_on=0
                done
                local new_val=1
                [ "$all_on" -eq 1 ] && new_val=0
                for ((i=0; i<count; i++)); do
                    selected[$i]=$new_val
                done
                ;;
            $'\x1b')
                read -rsn1 seq1
                read -rsn1 seq2
                case "$seq2" in
                    A) cursor=$(( (cursor - 1 + count) % count )) ;;
                    B) cursor=$(( (cursor + 1) % count )) ;;
                esac
                ;;
            j) cursor=$(( (cursor + 1) % count )) ;;
            k) cursor=$(( (cursor - 1 + count) % count )) ;;
        esac

        for ((i=0; i<total_lines; i++)); do
            printf "\033[A\033[2K"
        done
        draw_list
    done

    printf "\033[?25h"

    REPOS_TO_ADD=()
    for ((i=0; i<count; i++)); do
        if [ "${selected[$i]}" -eq 1 ]; then
            REPOS_TO_ADD+=("${candidates[$i]}")
        fi
    done

    if [ ${#REPOS_TO_ADD[@]} -eq 0 ]; then
        log_error "リポジトリが1つも選択されていません"
        exit 1
    fi

    echo ""
    log_info "追加リポジトリ: ${REPOS_TO_ADD[*]}"
    echo ""
}

# 既存セッションにリポジトリを追加
add_to_session() {
    local add_targets=("$@")

    # セッション存在確認
    if ! tmux has-session -t "$SESSION_NAME" 2>/dev/null; then
        log_error "セッション '$SESSION_NAME' が存在しません"
        echo "hb start で起動してください"
        exit 1
    fi

    # エージェントCLI別のコマンドを設定
    if [ "$AGENT_CLI" = "codex" ]; then
        WORKER_CMD="codex --full-auto"
    else
        WORKER_CMD="claude --dangerously-skip-permissions"
    fi

    # 稼働中のリポジトリを取得
    local running_str
    running_str=$(get_running_repos)
    local running=($running_str)

    log_info "稼働中: ${running[*]:-なし}"

    # hub.yamlの全repoから稼働中を除外 → 追加候補
    local candidates=()
    for repo_name in "${REPOS[@]}"; do
        local is_running=false
        for r in "${running[@]}"; do
            if [ "$repo_name" = "$r" ]; then
                is_running=true
                break
            fi
        done
        if [ "$is_running" = false ]; then
            candidates+=("$repo_name")
        fi
    done

    if [ ${#add_targets[@]} -gt 0 ]; then
        # 直接指定モード: 指定されたrepoをバリデーション
        REPOS_TO_ADD=()
        for target in "${add_targets[@]}"; do
            # hub.yamlに存在するか
            local found=false
            for repo_name in "${REPOS[@]}"; do
                if [ "$target" = "$repo_name" ]; then
                    found=true
                    break
                fi
            done
            if [ "$found" = false ]; then
                log_error "不明なリポジトリ: $target"
                continue
            fi
            # 既に起動中か
            local is_running=false
            for r in "${running[@]}"; do
                if [ "$target" = "$r" ]; then
                    is_running=true
                    break
                fi
            done
            if [ "$is_running" = true ]; then
                log_warn "$target は既に起動中です（スキップ）"
                continue
            fi
            REPOS_TO_ADD+=("$target")
        done

        if [ ${#REPOS_TO_ADD[@]} -eq 0 ]; then
            log_error "追加するリポジトリがありません"
            exit 1
        fi
    else
        # TUI選択モード
        select_repos_to_add "${candidates[@]}"
    fi

    log_info "ペインを追加中..."

    # 端末高さから1列あたりの最大行数を計算
    local term_height
    term_height=$(tmux display-message -p -t "$SESSION_NAME:all" '#{window_height}')
    local min_pane_height=8
    local max_per_col=$(( (term_height - 1) / min_pane_height ))
    [ "$max_per_col" -lt 1 ] && max_per_col=1

    # 現在の最右端・最下端のワーカーペインを探す（追加の起点）
    # pane_left が最大 → 最右カラム、その中で pane_top が最大 → 最下ペイン
    local last_worker_pane
    last_worker_pane=$(tmux list-panes -t "$SESSION_NAME:all" \
        -F '#{pane_index} #{pane_left} #{pane_top} #{@role}' | \
        awk '$4 != "" && $4 != "🎯" {print $2, $3, $1}' | \
        sort -k1,1n -k2,2n | tail -1 | awk '{print $3}')

    # ワーカーが1つもない場合はorchを起点に
    [ -z "$last_worker_pane" ] && last_worker_pane=0

    # 最右カラムに何行入っているか数える（新カラムが必要か判断）
    local rightmost_left
    rightmost_left=$(tmux list-panes -t "$SESSION_NAME:all" \
        -F '#{pane_left} #{@role}' | \
        awk '$2 != "" && $2 != "🎯" {print $1}' | \
        sort -n | tail -1)
    local panes_in_rightmost_col=0
    if [ -n "$rightmost_left" ]; then
        panes_in_rightmost_col=$(tmux list-panes -t "$SESSION_NAME:all" \
            -F '#{pane_left} #{@role}' | \
            awk -v col="$rightmost_left" '$1==col && $2 != "" && $2 != "🎯" {count++} END {print count+0}')
    fi

    local added_panes=()
    local added_names=()

    for repo_name in "${REPOS_TO_ADD[@]}"; do
        local repo_path
        repo_path=$(resolve_repo_path "$repo_name") || continue

        log_info "エージェント起動: $repo_name ($repo_path) [自動承認]"

        local new_pane
        if [ "$panes_in_rightmost_col" -lt "$max_per_col" ]; then
            # 現在のカラムに空きあり → 縦分割
            new_pane=$(tmux split-window -v \
                -t "$SESSION_NAME:all.$last_worker_pane" \
                -c "$repo_path" -P -F '#{pane_index}' 2>/dev/null)
        fi

        if [ -z "$new_pane" ]; then
            # スペース不足 or カラム満杯 → 新カラムを横分割で作成
            # orchestratorペイン(0)は常に全高なので、そこから -h で新カラムを作る
            # ただし既存カラムの右側に挿入されるよう last_worker_pane から -h を試みる
            new_pane=$(tmux split-window -h \
                -t "$SESSION_NAME:all.$last_worker_pane" \
                -c "$repo_path" -P -F '#{pane_index}' 2>/dev/null)
            panes_in_rightmost_col=0
        fi

        if [ -z "$new_pane" ]; then
            log_error "ペインの追加に失敗: $repo_name (スペース不足)"
            continue
        fi

        tmux set-option -p -t "$SESSION_NAME:all.$new_pane" @role "📦 $repo_name"
        tmux send-keys -t "$SESSION_NAME:all.$new_pane" "$WORKER_CMD" Enter

        added_panes+=("$new_pane")
        added_names+=("$repo_name")
        last_worker_pane=$new_pane
        panes_in_rightmost_col=$(( panes_in_rightmost_col + 1 ))

        sleep 1
    done

    # エージェントCLIの起動を待つ
    log_info "$AGENT_CLI 起動を待機中..."
    sleep 5

    # 初期メッセージ送信
    for ((i=0; i<${#added_panes[@]}; i++)); do
        local target_pane=${added_panes[$i]}
        local repo_name=${added_names[$i]}
        local init_msg
        if [ "$AGENT_CLI" = "codex" ]; then
            init_msg="${repo_name}担当。報告はtmuxで: tmux send-keys -t ${SESSION_NAME}:all.0 '【受領】${repo_name}: 内容'; tmux send-keys -t ${SESSION_NAME}:all.0 Enter"
        else
            init_msg="${repo_name}担当。報告は /report 受領 または /report 完了 で。"
        fi
        tmux send-keys -t "$SESSION_NAME:all.$target_pane" "$init_msg"
        sleep 0.2
        tmux send-keys -t "$SESSION_NAME:all.$target_pane" Enter
        sleep 0.5
    done

    log_success "リポジトリを追加しました"
    echo ""
    echo "=== 追加されたペイン ==="
    local add_map="ペイン追加: "
    for ((i=0; i<${#added_panes[@]}; i++)); do
        echo "  ${added_panes[$i]}: ${added_names[$i]}"
        add_map="${add_map}${added_panes[$i]}=${added_names[$i]} "
    done
    echo ""

    tmux send-keys -t "$SESSION_NAME:all.0" "${add_map}。指示は tmux send-keys -t ${SESSION_NAME}:all.N で送信。"
    sleep 0.2
    tmux send-keys -t "$SESSION_NAME:all.0" Enter
}

# メイン
main() {
    local dry_run=false
    local skip_select=false
    local add_mode=false
    local add_targets=()

    # 引数解析
    while [ $# -gt 0 ]; do
        case "$1" in
            --dry-run)
                dry_run=true
                ;;
            --all)
                skip_select=true
                ;;
            --add)
                add_mode=true
                ;;
            --agent)
                shift
                AGENT_CLI="$1"
                if [ "$AGENT_CLI" != "claude" ] && [ "$AGENT_CLI" != "codex" ]; then
                    log_error "不正なエージェント: $AGENT_CLI (claude または codex を指定)"
                    exit 1
                fi
                ;;
            *)
                # --add モード中なら位置引数はリポジトリ名
                if [ "$add_mode" = true ] && [ ! -d "$1" ]; then
                    add_targets+=("$1")
                fi
                # ディレクトリ引数は既に処理済み
                ;;
        esac
        shift
    done

    echo "========================================"
    echo "  Project Hub - Multi-Repo Orchestrator"
    echo "========================================"
    echo ""
    log_info "プロジェクトディレクトリ: $HUB_DIR"
    echo ""

    # AGENT_CLI が未設定の場合、hub.yaml から先に読み取る（依存チェック用）
    if [ -z "$AGENT_CLI" ] && [ -f "$CONFIG_FILE" ] && command -v yq &> /dev/null; then
        AGENT_CLI=$(yq '.agent.cli // "claude"' "$CONFIG_FILE")
    fi
    # yqがない場合やhub.yamlがない場合のフォールバック
    AGENT_CLI="${AGENT_CLI:-claude}"

    check_dependencies
    parse_config

    if [ "$dry_run" = true ]; then
        log_info "Dry run モード - セッションは作成しません"
        log_info "エージェントCLI: $AGENT_CLI"
        echo ""
        echo "検出されたリポジトリ:"
        for repo_name in "${REPOS[@]}"; do
            local repo_path=$(resolve_repo_path "$repo_name" 2>/dev/null || echo "NOT FOUND")
            echo "  - $repo_name: $repo_path"
        done
        exit 0
    fi

    # --add モード
    if [ "$add_mode" = true ]; then
        add_to_session "${add_targets[@]}"
        return
    fi

    if [ "$skip_select" = false ]; then
        select_repos
    fi
    start_tmux_session

    # 自動的にアタッチするか確認
    read -p "セッションにアタッチしますか? [Y/n] " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Nn]$ ]]; then
        tmux attach -t "$SESSION_NAME"
    fi
}

main "$@"
