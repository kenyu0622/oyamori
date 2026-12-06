import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // ローカル開発は Supabase の site_url に合わせて 127.0.0.1 で開く
  allowedDevOrigins: ["127.0.0.1"],
  cacheComponents: true,
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
