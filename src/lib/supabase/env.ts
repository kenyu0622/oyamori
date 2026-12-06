// Supabase の接続先。ブラウザでも使うので NEXT_PUBLIC_ を付ける(公開してよい値だけ)
// NEXT_PUBLIC_ の値はビルド時に埋め込まれるため、process.env.XXX と直接書く必要がある
export function supabaseEnv() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !publishableKey) {
    throw new Error(
      "NEXT_PUBLIC_SUPABASE_URL と NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY を .env.local に設定してください(.env.local.example を参照)",
    );
  }
  return { url, publishableKey };
}
