#!/bin/bash
#
# Project Hub - マルチリポジトリエージェント起動スクリプト
#
# 使い方:
#   ./scripts/start.sh          # 全エージェント起動
#   ./scripts/start.sh --dry-run # 設定確認のみ
#

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# プロジェクトディレクトリ（引数または環境変数またはスクリプトの親）
if [ -n "$1" ] && [ -d "$1" ]; then
    HUB_DIR="$1"
elif [ -n "$PROJECT_DIR" ]; then
    HUB_DIR="$PROJECT_DIR"
else
    HUB_DIR="$(dirname "$SCRIPT_DIR")"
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

    if ! command -v claude &> /dev/null; then
        missing+=("claude (Claude Code CLI)")
    fi

    if [ ${#missing[@]} -ne 0 ]; then
        log_error "以下のツールがインストールされていません:"
        for tool in "${missing[@]}"; do
            echo "  - $tool"
        done
        echo ""
        echo "インストール方法:"
        echo "  brew install tmux yq"
        echo "  Claude Code: https://claude.ai/code"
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

    # オーケストレーター用のペイン（最初のペイン）- 許可プロンプトあり
    log_info "エージェント起動: orchestrator ($HUB_DIR) [許可プロンプトあり]"
    tmux set-option -p -t "$SESSION_NAME:all.0" @role "🎯 orchestrator"
    tmux send-keys -t "$SESSION_NAME:all" "claude" Enter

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

        # Claude Code起動
        tmux send-keys -t "$SESSION_NAME:all.$pane_count" "claude --dangerously-skip-permissions" Enter

        # 各エージェント起動間に少し待つ
        sleep 1

        pane_count=$((pane_count + 1))
    done

    # オーケストレーターペインを選択状態に
    tmux select-pane -t "$SESSION_NAME:all.0"

    # Claude Codeの起動を待つ
    log_info "Claude Code起動を待機中..."
    sleep 5

    pane_count=1
    for repo_name in "${REPOS[@]}"; do
        # 短い初期メッセージ（報告コマンドは短縮形で記載）
        local init_msg="${repo_name}担当。報告時Bash: tmux send-keys -t ${SESSION_NAME}:all.0 'MSG'; tmux send-keys -t ${SESSION_NAME}:all.0 Enter"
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
    for repo_name in "${REPOS[@]}"; do
        echo "  $pane_num: $repo_name"
        pane_num=$((pane_num + 1))
    done
    echo ""
    echo "セッションにアタッチ: tmux attach -t $SESSION_NAME"
    echo "ペイン切り替え: Ctrl+B → q (番号表示) → 番号キー"
    echo ""
}

# メイン
main() {
    local dry_run=false

    # 引数解析
    for arg in "$@"; do
        case "$arg" in
            --dry-run)
                dry_run=true
                ;;
        esac
    done

    echo "========================================"
    echo "  Project Hub - Multi-Repo Orchestrator"
    echo "========================================"
    echo ""
    log_info "プロジェクトディレクトリ: $HUB_DIR"
    echo ""

    check_dependencies
    parse_config

    if [ "$dry_run" = true ]; then
        log_info "Dry run モード - セッションは作成しません"
        echo ""
        echo "検出されたリポジトリ:"
        for repo_name in "${REPOS[@]}"; do
            local repo_path=$(resolve_repo_path "$repo_name" 2>/dev/null || echo "NOT FOUND")
            echo "  - $repo_name: $repo_path"
        done
        exit 0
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
