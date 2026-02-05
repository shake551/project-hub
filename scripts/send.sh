#!/bin/bash
#
# エージェントにメッセージを送信するヘルパースクリプト
#
# 使い方:
#   ./scripts/send.sh backend "ユーザー登録APIを実装して"
#   ./scripts/send.sh app "ログイン画面を作成して"
#   ./scripts/send.sh all "現在の進捗を報告して"
#

set -e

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

if [ $# -lt 2 ]; then
    echo "使い方: $0 <target> <message>"
    echo ""
    echo "target:"
    echo "  - リポジトリ名 (backend, app, etc.)"
    echo "  - 'all' で全エージェントに送信"
    echo "  - 'orchestrator' でオーケストレーターに送信"
    echo ""
    echo "例:"
    echo "  $0 backend 'ユーザー登録APIを実装して'"
    echo "  $0 all '現在の進捗を報告して'"
    exit 1
fi

TARGET=$1
MESSAGE=$2

send_message() {
    local window=$1
    local msg=$2

    echo "[送信] $window: $msg"

    # メッセージを送信（2段階で送る - 記事の推奨方式）
    tmux send-keys -t "$SESSION_NAME:$window" "$msg"
    sleep 0.1
    tmux send-keys -t "$SESSION_NAME:$window" Enter
}

if [ "$TARGET" == "all" ]; then
    # 全リポジトリに送信
    REPOS=($(yq '.repos | keys | .[]' "$CONFIG_FILE"))
    for repo in "${REPOS[@]}"; do
        send_message "$repo" "$MESSAGE"
    done
elif [ "$TARGET" == "orchestrator" ]; then
    send_message "orchestrator" "$MESSAGE"
else
    # 特定のリポジトリに送信
    send_message "$TARGET" "$MESSAGE"
fi

echo "[完了]"
