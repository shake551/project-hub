#!/bin/bash
#
# Project Hub 初期化スクリプト
#
# 使い方:
#   cd your-project/
#   /path/to/project-hub/scripts/init.sh
#

set -e

# 色付き出力
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_detect() { echo -e "${CYAN}[検出]${NC} $1"; }

PROJECT_DIR="${1:-$(pwd)}"
PROJECT_NAME=$(basename "$PROJECT_DIR")
TMP_DIR=$(mktemp -d)

cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "========================================"
echo "  Project Hub - 初期化"
echo "========================================"
echo ""
log_info "プロジェクトディレクトリ: $PROJECT_DIR"
log_info "プロジェクト名: $PROJECT_NAME"
echo ""

# 技術スタック検出関数
detect_tech_stack() {
    local dir=$1
    local repo_name=$2
    local techs=""
    local role=""

    # Node.js / JavaScript / TypeScript
    if [ -f "$dir/package.json" ]; then
        techs="Node.js"

        if [ -f "$dir/tsconfig.json" ]; then
            techs="$techs TypeScript"
        fi

        # フレームワーク検出
        if grep -q '"next"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Next.js"
            role="フロントエンド"
        elif grep -q '"nuxt"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Nuxt.js"
            role="フロントエンド"
        elif grep -q '"react"' "$dir/package.json" 2>/dev/null; then
            techs="$techs React"
            role="フロントエンド"
        elif grep -q '"vue"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Vue.js"
            role="フロントエンド"
        elif grep -q '"@angular/core"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Angular"
            role="フロントエンド"
        elif grep -q '"express"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Express"
            role="バックエンドAPI"
        elif grep -q '"@nestjs/core"' "$dir/package.json" 2>/dev/null; then
            techs="$techs NestJS"
            role="バックエンドAPI"
        elif grep -q '"hono"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Hono"
            role="バックエンドAPI"
        elif grep -q '"fastify"' "$dir/package.json" 2>/dev/null; then
            techs="$techs Fastify"
            role="バックエンドAPI"
        fi
    fi

    # Flutter / Dart
    if [ -f "$dir/pubspec.yaml" ]; then
        techs="Flutter Dart"
        role="モバイルアプリ"
    fi

    # Go
    if [ -f "$dir/go.mod" ]; then
        techs="Go"
        if grep -q "gin-gonic" "$dir/go.mod" 2>/dev/null; then
            techs="$techs Gin"
        elif grep -q "echo" "$dir/go.mod" 2>/dev/null; then
            techs="$techs Echo"
        fi
        role="バックエンドAPI"
    fi

    # Python
    if [ -f "$dir/requirements.txt" ] || [ -f "$dir/pyproject.toml" ]; then
        techs="Python"
        if grep -q "fastapi" "$dir/requirements.txt" 2>/dev/null || grep -q "fastapi" "$dir/pyproject.toml" 2>/dev/null; then
            techs="$techs FastAPI"
            role="バックエンドAPI"
        elif grep -q "django" "$dir/requirements.txt" 2>/dev/null; then
            techs="$techs Django"
            role="バックエンドAPI"
        elif grep -q "flask" "$dir/requirements.txt" 2>/dev/null; then
            techs="$techs Flask"
            role="バックエンドAPI"
        fi
    fi

    # Ruby
    if [ -f "$dir/Gemfile" ]; then
        techs="Ruby"
        if grep -q "rails" "$dir/Gemfile" 2>/dev/null; then
            techs="$techs Rails"
            role="バックエンドAPI"
        fi
    fi

    # Rust
    if [ -f "$dir/Cargo.toml" ]; then
        techs="Rust"
        role="バックエンドAPI"
    fi

    # ディレクトリ名からの推測（フォールバック）
    if [ -z "$role" ]; then
        local dirname_lower=$(echo "$repo_name" | tr '[:upper:]' '[:lower:]')
        case "$dirname_lower" in
            *backend*|*api*|*server*)
                role="バックエンドAPI"
                ;;
            *frontend*|*web*|*client*)
                role="フロントエンド"
                ;;
            *app*|*mobile*|*ios*|*android*)
                role="モバイルアプリ"
                ;;
            *infra*|*deploy*)
                role="インフラ"
                ;;
            *)
                role="不明"
                ;;
        esac
    fi

    # 一時ファイルに保存
    echo "$techs" > "$TMP_DIR/${repo_name}.tech"
    echo "$role" > "$TMP_DIR/${repo_name}.role"

    log_detect "$repo_name: $role ($techs)"
}

# サブディレクトリをスキャン
scan_directories() {
    local dirs=""

    for dir in "$PROJECT_DIR"/*/; do
        [ -d "$dir" ] || continue

        local dirname=$(basename "$dir")

        # 除外パターン
        case "$dirname" in
            node_modules|.git|.idea|.vscode|__pycache__|.tasks|docs|scripts|.hub|vendor|build|dist|target)
                continue
                ;;
        esac

        # プロジェクトらしきディレクトリか判定
        if [ -f "$dir/package.json" ] || \
           [ -f "$dir/pubspec.yaml" ] || \
           [ -f "$dir/go.mod" ] || \
           [ -f "$dir/Cargo.toml" ] || \
           [ -f "$dir/requirements.txt" ] || \
           [ -f "$dir/pyproject.toml" ] || \
           [ -f "$dir/Gemfile" ] || \
           [ -f "$dir/build.gradle" ] || \
           [ -f "$dir/build.gradle.kts" ] || \
           [ -f "$dir/Package.swift" ] || \
           [ -d "$dir/.git" ]; then
            if [ -z "$dirs" ]; then
                dirs="$dirname"
            else
                dirs="$dirs $dirname"
            fi
        fi
    done

    echo "$dirs"
}

# メイン処理
main() {
    # サブディレクトリをスキャン
    log_info "サブディレクトリをスキャン中..."
    REPOS=$(scan_directories)

    if [ -z "$REPOS" ]; then
        log_warn "プロジェクトディレクトリが見つかりませんでした"
        echo ""
        echo "以下のようなディレクトリ構成を期待しています:"
        echo "  $PROJECT_NAME/"
        echo "  ├── backend/"
        echo "  ├── frontend/"
        echo "  └── ..."
        exit 1
    fi

    # 配列に変換
    REPOS_ARRAY=($REPOS)

    echo ""
    log_info "検出されたディレクトリ: ${#REPOS_ARRAY[@]}個"
    echo ""

    # 各ディレクトリの情報を収集
    for repo in $REPOS; do
        detect_tech_stack "$PROJECT_DIR/$repo" "$repo"
    done

    echo ""

    # 確認
    read -p "この構成で初期化しますか? [Y/n] " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Nn]$ ]]; then
        log_info "キャンセルしました"
        exit 0
    fi

    # ディレクトリ作成
    log_info "ディレクトリを作成中..."
    mkdir -p "$PROJECT_DIR/.hub"
    mkdir -p "$PROJECT_DIR/.tasks/history"
    mkdir -p "$PROJECT_DIR/docs"

    # hub.yaml 生成
    log_info "hub.yaml を生成中..."

    cat > "$PROJECT_DIR/hub.yaml" << EOF
# Project Hub Configuration
# 自動生成: $(date '+%Y-%m-%d %H:%M:%S')

project:
  name: "$PROJECT_NAME"
  description: ""

agent:
  cli: "claude"  # "claude" or "codex"

orchestrator:
  role: |
    あなたはプロジェクト全体の**設計・計画・委譲担当**です。
    実装は一切行わず、各エージェントに任せます。

    ## 責務
    1. ユーザーの要求を分析し、各リポジトリへのタスクに分解
    2. .tasks/current.md にタスク計画を記載
    3. tmux send-keys で各エージェントに指示を送信
    4. **エージェントからの完了報告を待つ**（自分で確認しに行かない）
    5. 完了報告を受けたら次のタスクへ

    ## 絶対禁止事項
    - コードを直接編集しない
    - ファイルを直接読んで進捗確認しない（マイクロマネジメント禁止）
    - 各リポジトリのディレクトリに移動しない
    - エージェントの作業中に割り込まない

    ## 指示の出し方
    tmux send-keys -t SESSION:all.N "【タスク】内容"
    tmux send-keys -t SESSION:all.N Enter
    （Nはペイン番号: 1=最初のrepo, 2=2番目...）

    ## 待ち方
    【受領】→【完了】の順で届く。届かなければ要確認。

repos:
EOF

    # 各リポジトリの設定を追加
    for repo in $REPOS; do
        local tech=$(cat "$TMP_DIR/${repo}.tech" 2>/dev/null || echo "")
        local role=$(cat "$TMP_DIR/${repo}.role" 2>/dev/null || echo "不明")

        cat >> "$PROJECT_DIR/hub.yaml" << EOF
  $repo:
    path: "./$repo"
    role: "$role"
    tech_stack:
EOF
        # tech_stackを配列として出力
        if [ -n "$tech" ]; then
            for t in $tech; do
                echo "      - \"$t\"" >> "$PROJECT_DIR/hub.yaml"
            done
        else
            echo "      - \"未検出\"" >> "$PROJECT_DIR/hub.yaml"
        fi

        cat >> "$PROJECT_DIR/hub.yaml" << EOF
    context: |
      # ${repo}の詳細をここに記載

EOF
    done

    # 残りの設定
    cat >> "$PROJECT_DIR/hub.yaml" << EOF
communication:
  task_file: ".tasks/current.md"
  shared_docs:
    - "docs/api-spec.md"
    - "docs/decisions.md"

tmux:
  session_name: "$PROJECT_NAME"
  layout: "tiled"
EOF

    # CLAUDE.md 生成
    log_info "CLAUDE.md を生成中..."
    cat > "$PROJECT_DIR/CLAUDE.md" << 'CLAUDEMD'
# Project Hub - Orchestrator

あなたは**委譲専門のオーケストレーター**です。
自分では実装せず、計画と指示出しのみ行います。

## 重要な原則

1. **コードを書かない** - 実装は全てエージェントに任せる
2. **マイクロマネジメントしない** - 進捗を自分で確認しに行かない
3. **完了報告を待つ** - エージェントからの報告を待つ
4. **このディレクトリのファイルのみ編集** - hub.yaml, .tasks/, docs/ のみ

## ワークフロー

### Step 1: 計画
1. `hub.yaml` で各リポジトリの役割を確認
2. タスクを分解して `.tasks/current.md` に記載

### Step 2: 指示
各エージェントにtmuxで指示を送る:
```bash
# 重要: メッセージとEnterは分けて送信する
tmux send-keys -t SESSION:all.1 "【タスク】○○を実装して。完了したら報告してください。"
tmux send-keys -t SESSION:all.1 Enter
```
（ペイン番号: 1=最初のrepo, 2=2番目...）

**注意**: 指示は1行で書く（改行を入れない）

### Step 3: 待機
**指示を出したら待つ。自分から確認しに行かない。**

エージェントからは2種類の報告が届きます:

1. **受領報告**（タスク受け取り確認）:
```
【受領】repo_name: タスク内容を開始します
```

2. **完了報告**:
```
【完了】repo_name: 実施内容の要約
```

**受領報告が来ない場合**: エージェントが起動していない可能性あり。ユーザーに確認を依頼。

### Step 4: 次へ
完了報告を受けたら:
1. `.tasks/current.md` を更新（完了マーク）
2. 次のタスクがあれば次のエージェントに指示
3. 全タスク完了ならユーザーに報告

## 禁止事項

- ❌ 各リポジトリのコードを読む・編集する
- ❌ tmux capture-pane で進捗を確認する
- ❌ エージェントの作業中に追加指示を出す
- ❌ 「確認します」「見てみます」と言って調査する

## 指示テンプレート

```bash
tmux send-keys -t SESSION:all.N "【タスク】○○"
tmux send-keys -t SESSION:all.N Enter
```

ワーカー報告: tmux send-keys -t SESSION:all.0 'MSG'; tmux send-keys -t SESSION:all.0 Enter
CLAUDEMD

    # AGENTS.md 生成（Codex CLI用）
    log_info "AGENTS.md を生成中..."
    cat > "$PROJECT_DIR/AGENTS.md" << 'AGENTSMD'
# Project Hub - Orchestrator

あなたは**委譲専門のオーケストレーター**です。
自分では実装せず、計画と指示出しのみ行います。

## 重要な原則

1. **コードを書かない** - 実装は全てエージェントに任せる
2. **マイクロマネジメントしない** - 進捗を自分で確認しに行かない
3. **完了報告を待つ** - エージェントからの報告を待つ
4. **このディレクトリのファイルのみ編集** - hub.yaml, .tasks/, docs/ のみ

## ワークフロー

### Step 1: 計画
1. `hub.yaml` で各リポジトリの役割を確認
2. タスクを分解して `.tasks/current.md` に記載

### Step 2: 指示
各エージェントにtmuxで指示を送る:
```bash
# 重要: メッセージとEnterは分けて送信する
tmux send-keys -t SESSION:all.1 "【タスク】○○を実装して。完了したら報告してください。"
tmux send-keys -t SESSION:all.1 Enter
```
（ペイン番号: 1=最初のrepo, 2=2番目...）

**注意**: 指示は1行で書く（改行を入れない）

### Step 3: 待機
**指示を出したら待つ。自分から確認しに行かない。**

エージェントからは2種類の報告が届きます:

1. **受領報告**（タスク受け取り確認）:
```
【受領】repo_name: タスク内容を開始します
```

2. **完了報告**:
```
【完了】repo_name: 実施内容の要約
```

**受領報告が来ない場合**: エージェントが起動していない可能性あり。ユーザーに確認を依頼。

### Step 4: 次へ
完了報告を受けたら:
1. `.tasks/current.md` を更新（完了マーク）
2. 次のタスクがあれば次のエージェントに指示
3. 全タスク完了ならユーザーに報告

## 禁止事項

- 各リポジトリのコードを読む・編集する
- tmux capture-pane で進捗を確認する
- エージェントの作業中に追加指示を出す
- 「確認します」「見てみます」と言って調査する

## 指示テンプレート

```bash
tmux send-keys -t SESSION:all.N "【タスク】○○"
tmux send-keys -t SESSION:all.N Enter
```

ワーカー報告: tmux send-keys -t SESSION:all.0 'MSG'; tmux send-keys -t SESSION:all.0 Enter
AGENTSMD

    # タスクファイル生成
    log_info "タスク管理ファイルを生成中..."
    cat > "$PROJECT_DIR/.tasks/current.md" << EOF
# 現在のタスク

## ステータス
- [ ] 未着手
- [~] 進行中
- [x] 完了

---

## 目標

>

---

## タスク一覧

EOF

    for repo in $REPOS; do
        cat >> "$PROJECT_DIR/.tasks/current.md" << EOF
### $repo

| タスク | ステータス | 備考 |
|--------|-----------|------|
| - | - | - |

EOF
    done

    # docs生成
    if [ ! -f "$PROJECT_DIR/docs/api-spec.md" ]; then
        cat > "$PROJECT_DIR/docs/api-spec.md" << 'EOF'
# API仕様

## Base URL
- 開発: `http://localhost:3000/api`

## エンドポイント

<!-- ここにAPI仕様を記載 -->
EOF
    fi

    if [ ! -f "$PROJECT_DIR/docs/decisions.md" ]; then
        cat > "$PROJECT_DIR/docs/decisions.md" << 'EOF'
# 設計決定記録

<!-- ADRをここに記載 -->
EOF
    fi

    # 各ワーカーリポジトリに報告用スキルを作成
    log_info "ワーカーリポジトリに /report スキルを作成中..."
    for repo in $REPOS; do
        local cmd_dir="$PROJECT_DIR/$repo/.claude/commands"
        mkdir -p "$cmd_dir"

        if [ ! -f "$cmd_dir/report.md" ]; then
            cat > "$cmd_dir/report.md" << SKILLMD
# /report - オーケストレーターへ報告

Bashで実行:
\`\`\`bash
tmux send-keys -t $PROJECT_NAME:all.0 '【\$ARGUMENTS】$repo: 内容'; tmux send-keys -t $PROJECT_NAME:all.0 Enter
\`\`\`

例: \`/report 受領\` → \`【受領】$repo: 内容\` を送信
例: \`/report 完了\` → \`【完了】$repo: 内容\` を送信
SKILLMD
            log_success "$repo に /report スキルを作成"
        else
            log_info "$repo は既に /report スキルあり（スキップ）"
        fi
    done

    # 各ワーカーリポジトリにAGENTS.mdを生成
    log_info "ワーカーリポジトリに AGENTS.md を生成中..."
    for repo in $REPOS; do
        local repo_dir="$PROJECT_DIR/$repo"
        if [ ! -f "$repo_dir/AGENTS.md" ]; then
            local role=$(cat "$TMP_DIR/${repo}.role" 2>/dev/null || echo "不明")
            local tech=$(cat "$TMP_DIR/${repo}.tech" 2>/dev/null || echo "")
            cat > "$repo_dir/AGENTS.md" << AGENTSWORKERMD
# $repo - Worker Agent

あなたは **$role** 担当のワーカーエージェントです。

## 技術スタック
$tech

## 責務
- オーケストレーターからの指示に従って実装を行う
- 完了したらオーケストレーターに報告する

## 報告方法
タスク受領時:
\`\`\`bash
tmux send-keys -t $PROJECT_NAME:all.0 '【受領】$repo: 内容'; tmux send-keys -t $PROJECT_NAME:all.0 Enter
\`\`\`

タスク完了時:
\`\`\`bash
tmux send-keys -t $PROJECT_NAME:all.0 '【完了】$repo: 内容'; tmux send-keys -t $PROJECT_NAME:all.0 Enter
\`\`\`
AGENTSWORKERMD
            log_success "$repo に AGENTS.md を作成"
        else
            log_info "$repo は既に AGENTS.md あり（スキップ）"
        fi
    done

    # スクリプトへのシンボリックリンク作成
    SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
    log_info "CLIを作成中..."

    # hubコマンド作成
    cat > "$PROJECT_DIR/hb" << HUBEOF
#!/bin/bash
# Project Hub CLI

SCRIPT_DIR="$SCRIPT_DIR"
PROJECT_DIR="$PROJECT_DIR"
export PROJECT_DIR

SESSION_NAME=\$(yq '.tmux.session_name // "project-hub"' "\$PROJECT_DIR/hub.yaml" 2>/dev/null || echo "project-hub")

get_pane_index() {
    local target="\$1"
    local search_role
    if [ "\$target" = "orchestrator" ]; then
        search_role="🎯 orchestrator"
    else
        search_role="📦 \$target"
    fi
    tmux list-panes -t "\$SESSION_NAME:all" -F '#{pane_index} #{@role}' 2>/dev/null | while IFS= read -r line; do
        local idx="\${line%% *}"
        local role="\${line#* }"
        if [ "\$role" = "\$search_role" ]; then
            echo "\$idx"
            return 0
        fi
    done
    echo "-1"
}

show_help() {
    echo "Project Hub - マルチリポジトリオーケストレーション"
    echo ""
    echo "使い方:"
    echo "  hb <message>           オーケストレーターに指示"
    echo "  hb <command>           コマンド実行"
    echo ""
    echo "Commands:"
    echo "  start [--dry-run]   エージェント起動"
    echo "  add [repo]          既存セッションにリポジトリ追加"
    echo "  status              全体の状態確認"
    echo "  log [target]        出力ログ確認 (default: orchestrator)"
    echo "  attach              セッションに接続"
    echo "  stop                セッション終了"
    echo "  help                このヘルプ"
    echo ""
    echo "Examples:"
    echo "  hb start"
    echo "  hb 'ユーザー登録機能を設計して'"
    echo "  hb status"
    echo "  hb log"
    echo "  hb log backend"
    echo "  hb attach"
    echo ""
    echo "tmux操作:"
    echo "  Ctrl+B → 矢印    ペイン切替"
    echo "  Ctrl+B → q       ペイン番号表示"
    echo "  Ctrl+B → z       ペイン最大化/戻す"
    echo "  Ctrl+B → d       デタッチ"
}

send_to_orchestrator() {
    local msg="\$1"
    if ! tmux has-session -t "\$SESSION_NAME" 2>/dev/null; then
        echo "セッションが起動していません"
        echo "hb start で起動してください"
        exit 1
    fi
    echo "[送信] → orchestrator"
    tmux send-keys -t "\$SESSION_NAME:all.0" "\$msg"
    sleep 0.1
    tmux send-keys -t "\$SESSION_NAME:all.0" Enter
    echo "[完了] 応答は hb log で確認"
}

show_status() {
    if ! tmux has-session -t "\$SESSION_NAME" 2>/dev/null; then
        echo "セッションが起動していません"
        exit 1
    fi
    echo "=== Project Hub Status ==="
    echo ""
    tmux list-panes -t "\$SESSION_NAME:all" -F '#{pane_index} #{@role}' 2>/dev/null | while IFS= read -r line; do
        local idx="\${line%% *}"
        local role="\${line#* }"
        [ -z "\$role" ] && role="unknown"
        echo "\$role [pane \$idx]:"
        tmux capture-pane -t "\$SESSION_NAME:all.\$idx" -p 2>/dev/null | tail -5 | sed 's/^/  /'
        echo ""
    done
}

show_log() {
    local target="\${1:-orchestrator}"
    local lines="\${2:-30}"
    if ! tmux has-session -t "\$SESSION_NAME" 2>/dev/null; then
        echo "セッションが起動していません"
        exit 1
    fi
    local pane_index=\$(get_pane_index "\$target")
    if [ "\$pane_index" = "-1" ]; then
        echo "不明なターゲット: \$target"
        exit 1
    fi
    echo "=== \$target [pane \$pane_index] ==="
    tmux capture-pane -t "\$SESSION_NAME:all.\$pane_index" -p -S -\$lines
}

case "\$1" in
    start)
        shift
        "\$SCRIPT_DIR/start.sh" "\$PROJECT_DIR" "\$@"
        ;;
    add)
        shift
        "\$SCRIPT_DIR/start.sh" "\$PROJECT_DIR" --add "\$@"
        ;;
    status|s)
        show_status
        ;;
    log|l)
        shift
        show_log "\$@"
        ;;
    stop)
        if tmux has-session -t "\$SESSION_NAME" 2>/dev/null; then
            tmux kill-session -t "\$SESSION_NAME"
            echo "セッション '\$SESSION_NAME' を終了しました"
        else
            echo "セッション '\$SESSION_NAME' は存在しません"
        fi
        ;;
    attach|a)
        if tmux has-session -t "\$SESSION_NAME" 2>/dev/null; then
            tmux attach -t "\$SESSION_NAME:all"
        else
            echo "セッション '\$SESSION_NAME' は存在しません"
            echo "hb start で起動してください"
        fi
        ;;
    help|--help|-h|"")
        show_help
        ;;
    *)
        send_to_orchestrator "\$1"
        ;;
esac
HUBEOF
    chmod +x "$PROJECT_DIR/hb"

    echo ""
    log_success "初期化完了!"
    echo ""
    echo "========================================"
    echo "  次のステップ"
    echo "========================================"
    echo ""
    echo "1. 設定を確認・編集:"
    echo "   vim \$PROJECT_DIR/hub.yaml"
    echo ""
    echo "2. エージェントを起動:"
    echo "   cd $PROJECT_DIR"
    echo "   hb start"
    echo ""
}

main
