import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // 本番用イメージに、実行に必要なファイルだけを含めるため。
  output: "standalone",
};

export default nextConfig;
