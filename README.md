# おやもり

きょうだいで親の介護を分担するためのアプリです。帰省や通院の付き添いなどの活動と、介護にかかった費用を記録し、きょうだいの間の精算額を計算します。

- 仕様: [docs/requirements.md](docs/requirements.md)
- 実装計画: [docs/PLAN.md](docs/PLAN.md)
- 設計判断の記録: [docs/plan-review.md](docs/plan-review.md)
- Phase 0 のコード解説(Supabase・Vercel が初めての人向け): [docs/phase0-guide.md](docs/phase0-guide.md)

## 開発の始め方

必要なもの: Node.js 24(`.nvmrc`)、Docker

```sh
npm install
npm run db:start                 # ローカルの Supabase を起動(初回はイメージの取得に時間がかかる)
cp .env.local.example .env.local # 値は `npx supabase status` で確認して書き換える
npm run dev                      # http://127.0.0.1:3000
```

テスト:

```sh
npm test          # 単体テスト(Vitest)
npm run db:test   # DB のテスト(pgTAP)
npm run test:e2e  # E2E(Playwright。初回は `npx playwright install chromium`)
```
