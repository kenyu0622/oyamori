// ローカルの Supabase が送ったメールを、Mailpit の API から取り出す
// (ログインコードや通知メールを E2E テストで確かめるため)
const MAILPIT_URL = process.env.MAILPIT_URL ?? "http://127.0.0.1:54324";

type MessageSummary = { ID: string; Created: string };

// 宛先に届いた一番新しいメールの本文(テキスト)を返す。届くまで待つ
export async function latestMailText(
  to: string,
  { since = new Date(0), timeoutMs = 10_000 }: { since?: Date; timeoutMs?: number } = {},
): Promise<string> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const res = await fetch(
      `${MAILPIT_URL}/api/v1/search?query=${encodeURIComponent(`to:"${to}"`)}&limit=1`,
    );
    if (!res.ok) throw new Error(`Mailpit の検索に失敗しました: ${res.status}`);
    const { messages } = (await res.json()) as { messages: MessageSummary[] };
    const latest = messages[0];
    if (latest && new Date(latest.Created) >= since) {
      const msg = await fetch(`${MAILPIT_URL}/api/v1/message/${latest.ID}`);
      const { Text } = (await msg.json()) as { Text: string };
      return Text;
    }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`${to} 宛てのメールが ${timeoutMs}ms 以内に届きませんでした`);
}

// メール本文から 6 桁のログインコードを取り出す
export async function latestOtpCode(to: string, options?: { since?: Date }): Promise<string> {
  const text = await latestMailText(to, options);
  const code = text.match(/\b\d{6}\b/)?.[0];
  if (!code) throw new Error(`${to} 宛てのメールにログインコードがありません`);
  return code;
}
