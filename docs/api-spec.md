# API仕様

このドキュメントはバックエンドとフロントエンド間のインターフェースを定義します。

## Base URL

- 開発: `http://localhost:3000/api`
- 本番: `https://api.example.com`

## 認証

> 認証方式をここに記載（JWT, Session, etc.）

```
Authorization: Bearer <token>
```

---

## エンドポイント

### ユーザー

#### `POST /auth/login`

ログイン

**Request:**
```json
{
  "email": "string",
  "password": "string"
}
```

**Response:**
```json
{
  "token": "string",
  "user": {
    "id": "string",
    "email": "string",
    "name": "string"
  }
}
```

---

### リソース名

#### `GET /resources`

一覧取得

**Query Parameters:**
| パラメータ | 型 | 必須 | 説明 |
|-----------|------|------|------|
| page | number | No | ページ番号 |
| limit | number | No | 取得件数 |

**Response:**
```json
{
  "data": [],
  "pagination": {
    "page": 1,
    "limit": 20,
    "total": 100
  }
}
```

---

## 共通レスポンス

### エラー

```json
{
  "error": {
    "code": "ERROR_CODE",
    "message": "Human readable message"
  }
}
```

### エラーコード一覧

| コード | HTTPステータス | 説明 |
|--------|---------------|------|
| UNAUTHORIZED | 401 | 認証が必要 |
| FORBIDDEN | 403 | アクセス権限なし |
| NOT_FOUND | 404 | リソースが見つからない |
| VALIDATION_ERROR | 400 | バリデーションエラー |

---

*このドキュメントはオーケストレーターが管理します。変更時は両チームに通知してください。*
