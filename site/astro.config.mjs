// @ts-check
import { defineConfig } from "astro/config";

// Static output for Cloudflare Pages. Reads the latest GitHub release at
// build time so the download button always points at the current DMG.
export default defineConfig({ site: "https://spaceglide.pages.dev" });
