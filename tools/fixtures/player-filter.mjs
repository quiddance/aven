import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const source = readFileSync(new URL(
  "../../platforms/macos/chromium/embedder/aven_youtube_player_script.inc", import.meta.url), "utf8");
export const script = source.split('R"aven_player(')[1].split(')aven_player"')[0];

export function fixture() {
  const template = readFileSync(new URL("player-filter.html", import.meta.url), "utf8");
  if (/<\/script/i.test(script)) throw new Error("Player script cannot be inlined");
  return template.replace("/* AVEN_PLAYER_SCRIPT */", () => script);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.stdout.write(fixture());
