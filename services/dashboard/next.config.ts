import path from "node:path";
import type { NextConfig } from "next";

const config: NextConfig = {
  // Self-contained server output for the Docker image.
  output: "standalone",
  // In a pnpm monorepo, dependencies live in the repo-root node_modules; trace from the root.
  outputFileTracingRoot: path.join(__dirname, "../../"),
};

export default config;
