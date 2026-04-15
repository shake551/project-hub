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
start_tmux_session() {
    # 既存セッションがあれば終了
    if tmux has-session -t "$SESSION_NAME" 2>/dev/null; then
        log_warn "既存のセッション '$SESSION_NAME' を終了します"
        tmux kill-session -t "$SESSION_NAME"
    fi

    log_info "tmuxセッションを作成: $SESSION_NAME"

    # メインウィンドウを作成（全ペイン表示用）
    tmux new-session -d -s "$SESSION_NAME" -n "all" -c "$HUB_DIR"

    # ペインボーダーにタイトルを表示する設定
    tmux set-option -t "$SESSION_NAME" pane-border-status top
    tmux set-option -t "$SESSION_NAME" pane-border-format " #[fg=cyan,bold]#{pane_index}#[default] #{@role} "

    # エージェントCLI別のコマンドを設定
    if [ "$AGENT_CLI" = "codex" ]; then
        ORCHESTRATOR_CMD="codex"
        WORKER_CMD="codex --full-auto"
    else
        ORCHESTRATOR_CMD="claude"
        WORKER_CMD="claude --dangerously-skip-permissions"
    fi

    # オーケストレーター用のペイン（最初のペイン）- 許可プロンプトあり
    log_info "エージェント起動: orchestrator ($HUB_DIR) [許可プロンプトあり] (CLI: $AGENT_CLI)"
    tmux set-option -p -t "$SESSION_NAME:all.0" @role "🎯 orchestrator"
    tmux send-keys -t "$SESSION_NAME:all" "$ORCHESTRATOR_CMD" Enter

    # 各リポジトリ用のペインを作成 - 許可プロンプトなし（自動承認）
    # レイアウト: 左=orchestrator(50%), 右=workers(縦積み)
    local pane_count=1
    for repo_name in "${REPOS[@]}"; do
        local repo_path=$(resolve_repo_path "$repo_name")
        if [ $? -ne 0 ]; then
            continue
        fi

        log_info "エージェント起動: $repo_name ($repo_path) [自動承認]"

        if [ $pane_count -eq 1 ]; then
            # 最初のワーカー: orchestratorの右に水平分割
            tmux split-window -h -t "$SESSION_NAME:all.0" -c "$repo_path"
        else
            # 2番目以降: 直前のワーカーペインを垂直分割
            local prev_pane=$((pane_count - 1))
            tmux split-window -v -t "$SESSION_NAME:all.$prev_pane" -c "$repo_path"
        fi

        # ペインの役割を設定（ユーザー変数として保存）
        tmux set-option -p -t "$SESSION_NAME:all.$pane_count" @role "📦 $repo_name"

        # エージェントCLI起動
        tmux send-keys -t "$SESSION_NAME:all.$pane_count" "$WORKER_CMD" Enter

        # 各エージェント起動間に少し待つ
        sleep 1

        pane_count=$((pane_count + 1))
    done

    # オーケストレーターペインを選択状態に
    tmux select-pane -t "$SESSION_NAME:all.0"

    # エージェントCLIの起動を待つ
    log_info "$AGENT_CLI 起動を待機中..."
    sleep 5

    pane_count=1
    for repo_name in "${REPOS[@]}"; do
        # CLI別の初期メッセージ
        if [ "$AGENT_CLI" = "codex" ]; then
            local init_msg="${repo_name}担当。報告はtmuxで: tmux send-keys -t ${SESSION_NAME}:all.0 '【受領】${repo_name}: 内容'; tmux send-keys -t ${SESSION_NAME}:all.0 Enter"
        else
            local init_msg="${repo_name}担当。報告は /report 受領 または /report 完了 で。"
        fi
        tmux send-keys -t "$SESSION_NAME:all.$pane_count" "$init_msg"
        sleep 0.2
        tmux send-keys -t "$SESSION_NAME:all.$pane_count" Enter
        sleep 0.5
        pane_count=$((pane_count + 1))
    done

    log_success "全エージェントを起動しました"
    echo ""
    echo "=== ペイン配置 ==="
    echo "  0: orchestrator (指示役)"
    local pane_num=1
    local pane_map="現在のペイン配置: "
    for repo_name in "${REPOS[@]}"; do
        echo "  $pane_num: $repo_name"
        pane_map="${pane_map}${pane_num}=${repo_name} "
        pane_num=$((pane_num + 1))
    done
    echo ""
    echo "セッションにアタッチ: tmux attach -t $SESSION_NAME"
    echo "ペイン切り替え: Ctrl+B → q (番号表示) → 番号キー"
    echo ""

    # オーケストレーターにペイン配置を通知
    tmux send-keys -t "$SESSION_NAME:all.0" "${pane_map}。指示は tmux send-keys -t ${SESSION_NAME}:all.N で送信。"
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

    # 現在のペイン数を取得（新しいペインのインデックス計算用）
    local current_pane_count
    current_pane_count=$(tmux list-panes -t "$SESSION_NAME:all" | wc -l | tr -d ' ')

    log_info "ペインを追加中..."

    local pane_index=$current_pane_count
    for repo_name in "${REPOS_TO_ADD[@]}"; do
        local repo_path=$(resolve_repo_path "$repo_name")
        if [ $? -ne 0 ]; then
            continue
        fi

        log_info "エージェント起動: $repo_name ($repo_path) [自動承認]"

        # 既存ワーカーペインの最後を垂直分割
        local last_pane=$((pane_index - 1))
        tmux split-window -v -t "$SESSION_NAME:all.$last_pane" -c "$repo_path"

        # @role を設定
        tmux set-option -p -t "$SESSION_NAME:all.$pane_index" @role "📦 $repo_name"

        # エージェントCLI起動
        tmux send-keys -t "$SESSION_NAME:all.$pane_index" "$WORKER_CMD" Enter

        sleep 1

        pane_index=$((pane_index + 1))
    done

    # エージェントCLIの起動を待つ
    log_info "$AGENT_CLI 起動を待機中..."
    sleep 5

    # 初期メッセージ送信
    pane_index=$current_pane_count
    for repo_name in "${REPOS_TO_ADD[@]}"; do
        if [ "$AGENT_CLI" = "codex" ]; then
            local init_msg="${repo_name}担当。報告はtmuxで: tmux send-keys -t ${SESSION_NAME}:all.0 '【受領】${repo_name}: 内容'; tmux send-keys -t ${SESSION_NAME}:all.0 Enter"
        else
            local init_msg="${repo_name}担当。報告は /report 受領 または /report 完了 で。"
        fi
        tmux send-keys -t "$SESSION_NAME:all.$pane_index" "$init_msg"
        sleep 0.2
        tmux send-keys -t "$SESSION_NAME:all.$pane_index" Enter
        sleep 0.5
        pane_index=$((pane_index + 1))
    done

    log_success "リポジトリを追加しました"
    echo ""
    echo "=== 追加されたペイン ==="
    local add_map="ペイン追加: "
    pane_index=$current_pane_count
    for repo_name in "${REPOS_TO_ADD[@]}"; do
        echo "  $pane_index: $repo_name"
        add_map="${add_map}${pane_index}=${repo_name} "
        pane_index=$((pane_index + 1))
    done
    echo ""

    # オーケストレーターにペイン追加を通知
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
