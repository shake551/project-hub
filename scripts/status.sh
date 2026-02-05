#!/bin/bash
#
# 各エージェントの最新出力を確認するスクリプト
#
# 使い方:
#   ./scripts/status.sh          # 全エージェントの状態
#   ./scripts/status.sh backend  # 特定エージェントの詳細
#

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# プロジェクトディレクトリを探す
if [ -n "$PROJECT_DIR" ]; then
    HUB_DIR="$PROJECT_DIR"
elif [ -f "./hub.yaml" ]; then
    HUB_DIR="$(pwd)"
else
    HUB_DIR="$(dirname "$SCRIPT_DIR")"
fi

CONFIG_FILE="$HUB_DIR/hub.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
    echo "エラー: hub.yaml が見つかりません"
    exit 1
fi

SESSION_NAME=$(yq '.tmux.session_name // "project-hub"' "$CONFIG_FILE")
LINES=${2:-30}

show_pane_output() {
    local window=$1
    local lines=$2

    echo "========================================"
    echo " $window"
    echo "========================================"
    tmux capture-pane -t "$SESSION_NAME:$window" -p | tail -$lines
    echo ""
}

if [ -z "$1" ]; then
    # 全エージェントの状態を表示
    echo "オーケストレーター:"
    echo "----------------------------------------"
    tmux capture-pane -t "$SESSION_NAME:orchestrator" -p | tail -10
    echo ""

    REPOS=($(yq '.repos | keys | .[]' "$CONFIG_FILE"))
    for repo in "${REPOS[@]}"; do
        echo "$repo:"
        echo "----------------------------------------"
        tmux capture-pane -t "$SESSION_NAME:$repo" -p | tail -10
        echo ""
    done
else
    # 特定エージェントの詳細
    show_pane_output "$1" "$LINES"
fi
