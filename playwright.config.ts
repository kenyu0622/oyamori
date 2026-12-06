import { loadEnvConfig } from "@next/env";
import { defineConfig, devices } from "@playwright/test";

// テストの中からも Supabase に接続できるように、Next.js と同じ .env.local を読む
loadEnvConfig(process.cwd());

// E2E テスト。ローカルの Supabase(npx supabase start)が動いている前提
export default defineConfig({
  testDir: "./e2e",
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 2 : 0,
  reporter: process.env.CI ? "github" : "list",
  use: {
    baseURL: "http://127.0.0.1:3000",
    trace: "on-first-retry",
  },
  // スマホで使う前提なので、スマホの画面幅で確かめる
  projects: [{ name: "mobile", use: { ...devices["Pixel 7"] } }],
  webServer: {
    command: "npm run dev",
    url: "http://127.0.0.1:3000",
    reuseExistingServer: !process.env.CI,
  },
});
