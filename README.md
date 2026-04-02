# Project Hub

マルチリポジトリプロジェクトを複数のAIエージェント（Claude Code / Codex CLI）で協調開発するためのオーケストレーションツール。

## 概要

```
[ユーザー]
    ↓ 要求
[Orchestrator Agent] ← プロジェクトルート
    ↓ タスク分解・指示
    ├── [Backend Agent] ← backend/
    ├── [Frontend Agent] ← frontend/
    └── [App Agent] ← app/
```

## 必要なもの

```bash
brew install tmux yq

# エージェントCLI（いずれか一方）
# Claude Code
npm install -g @anthropic-ai/claude-code
# Codex CLI
npm install -g @openai/codex
```

## インストール

```bash
# グローバルコマンドとして登録（オプション）
ln -s /path/to/project-hub/scripts/hb /usr/local/bin/hub
```

## クイックスタート

```bash
# 1. プロジェクトディレクトリに移動
cd my-project/
#    my-project/
#    ├── backend/
#    └── frontend/

# 2. 初期化（サブディレクトリを自動検出）
hb init

# 3. 設定を確認・編集
vim hub.yaml

# 4. エージェント起動
hb start
```

## コマンド

```bash
hb init                       # プロジェクト初期化（サブディレクトリ自動検出）
hb start                      # エージェント起動（リポジトリ選択）
hb start --all                # 全リポジトリ起動（選択スキップ）
hb start --agent codex        # Codex CLIで起動
hb start --dry-run            # 設定確認のみ
hb add                        # 既存セッションにリポジトリ追加（TUI選択）
hb add <repo>                 # 既存セッションにリポジトリ追加（直接指定）
hb send <target> <message>    # エージェントにメッセージ送信
hb send all "進捗を報告して"   # 全エージェントに送信
hb status                     # 全エージェントの状態確認
hb status backend             # 特定エージェントの詳細
```

## 自動検出される技術スタック

| ファイル | 検出されるスタック |
|---------|-------------------|
| `package.json` | Node.js, React, Vue, Next.js, NestJS, etc. |
| `pubspec.yaml` | Flutter, Dart |
| `go.mod` | Go, Gin, Echo, Fiber |
| `requirements.txt` / `pyproject.toml` | Python, FastAPI, Django, Flask |
| `Gemfile` | Ruby, Rails |
| `Cargo.toml` | Rust, Actix, Axum |
| `*.xcodeproj` | Swift, iOS |
| `build.gradle` | Kotlin, Android |

## ファイル構成（初期化後）

```
my-project/
├── hub.yaml              # プロジェクト設定（編集可）
├── CLAUDE.md            # Claude Code用指示ファイル
├── AGENTS.md            # Codex CLI用指示ファイル
├── hb                   # プロジェクト専用CLIラッパー
├── .tasks/
│   ├── current.md       # タスク管理
│   └── history/
├── docs/
│   ├── api-spec.md      # API仕様（共有）
│   └── decisions.md     # 設計決定記録
├── backend/             # 既存リポジトリ
└── frontend/            # 既存リポジトリ
```

## tmux操作

セッション内での操作:

| キー | 動作 |
|------|------|
| `Ctrl+B` → `0-9` | ウィンドウ切り替え |
| `Ctrl+B` → `n` / `p` | 次/前のウィンドウ |
| `Ctrl+B` → `d` | デタッチ（バックグラウンド継続） |

```bash
# 再接続
tmux attach -t <project-name>

# セッション一覧
tmux list-sessions
```

## ワークフロー例

### 1. 機能追加

```
ユーザー → オーケストレーター:
「ユーザー登録機能を作りたい」

オーケストレーター:
1. API仕様を docs/api-spec.md に記載
2. タスクを .tasks/current.md に分解
3. 各エージェントに指示

Backend Agent: POST /auth/register 実装
Frontend Agent: 登録フォーム実装
```

### 2. バグ修正

```
ユーザー → オーケストレーター:
「ログインできないバグがある」

オーケストレーター:
1. 各エージェントに調査依頼
2. 原因特定後、修正担当を決定
3. 修正完了を確認
```

## 設定ファイル（hub.yaml）

```yaml
project:
  name: "my-saas"
  description: "SaaSアプリケーション"

agent:
  cli: "claude"  # "claude" or "codex"

orchestrator:
  role: |
    あなたはプロジェクト全体の設計・計画担当です。
    ...

repos:
  backend:
    path: "./backend"
    role: "バックエンドAPI"
    tech_stack:
      - "Node.js"
      - "NestJS"
    context: |
      - REST API提供
      - PostgreSQL使用

  frontend:
    path: "./frontend"
    role: "Webフロントエンド"
    tech_stack:
      - "TypeScript"
      - "Next.js"
    context: |
      - backendのAPIを利用

tmux:
  session_name: "my-saas"
```

## エージェントCLI切り替え

Claude Code と Codex CLI のどちらでも使えます。

| 用途 | Claude Code | Codex CLI |
|------|------------|-----------|
| 通常起動 | `claude` | `codex` |
| 自動承認 | `claude --dangerously-skip-permissions` | `codex --full-auto` |
| 指示ファイル | `CLAUDE.md` | `AGENTS.md` |

### 設定方法

**hub.yaml で設定（永続）:**
```yaml
agent:
  cli: "codex"
```

**コマンドラインでオーバーライド（一時的）:**
```bash
hb start --agent codex
```

コマンドラインの `--agent` フラグは hub.yaml の設定より優先されます。

## トラブルシューティング

### yqがない

```bash
brew install yq
```

### セッションが残っている

```bash
tmux kill-session -t <session-name>
```

### エージェントが応答しない

```bash
# 該当ウィンドウの出力確認
hb status backend

# ウィンドウを再作成
tmux kill-window -t <session>:backend
# → hb start で再起動
```

## ライセンス

MIT
