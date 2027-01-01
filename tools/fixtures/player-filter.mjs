import { execFileSync } from "node:child_process";
import { join } from "node:path";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const sdk = execFileSync("python3", [
  fileURLToPath(new URL("../../chromium/adblock/sdk.py", import.meta.url))
], { encoding: "utf8" }).trim();
const source = readFileSync(join(sdk, "lorica_youtube_player_script.inc"), "utf8");
export const script = source.split('R"lorica_player(')[1].split(')lorica_player"')[0];

export function fixture() {
  const template = readFileSync(new URL("player-filter.html", import.meta.url), "utf8");
  if (/<\/script/i.test(script)) throw new Error("Player script cannot be inlined");
  return template.replace("/* AVEN_PLAYER_SCRIPT */", () => script);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.stdout.write(fixture());
