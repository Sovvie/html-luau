"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const PROJECT_ROOT = path.resolve(__dirname, "..");
const RELEASE_DIR = path.join(PROJECT_ROOT, "dist", "release");
const ARTIFACTS_DIR = path.join(PROJECT_ROOT, "dist", "artifacts");

function getVersion() {
  const fromEnv = process.env.GITHUB_REF_NAME || process.env.RELEASE_VERSION || "";
  const trimmed = String(fromEnv).trim();
  if (trimmed) {
    return trimmed.replace(/^v/i, "");
  }
  const pkgPath = path.join(PROJECT_ROOT, "package.json");
  const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
  return String(pkg.version || "0.0.0").trim();
}

function zipDirectory(sourceDir, zipPath) {
  if (process.platform === "win32") {
    const src = sourceDir.replace(/'/g, "''");
    const dst = zipPath.replace(/'/g, "''");
    const ps = [
      "$ErrorActionPreference = 'Stop'",
      `if (Test-Path -LiteralPath '${dst}') { Remove-Item -LiteralPath '${dst}' -Force }`,
      `Compress-Archive -Path (Join-Path -Path '${src}' -ChildPath '*') -DestinationPath '${dst}' -Force`,
    ].join("; ");
    execFileSync("powershell.exe", ["-NoProfile", "-Command", ps], {
      stdio: "inherit",
    });
    return;
  }

  execFileSync("zip", ["-r", zipPath, "."], { cwd: sourceDir, stdio: "inherit" });
}

function main() {
  if (!fs.existsSync(RELEASE_DIR)) {
    throw new Error(
      `Missing ${RELEASE_DIR}. Run "npm run release:prep" first.`
    );
  }

  const entries = fs.readdirSync(RELEASE_DIR, { withFileTypes: true });
  const platforms = entries.filter((e) => e.isDirectory()).map((e) => e.name);
  if (platforms.length === 0) {
    throw new Error(`No platform folders found under ${RELEASE_DIR}.`);
  }

  fs.mkdirSync(ARTIFACTS_DIR, { recursive: true });
  const version = getVersion();

  for (const platform of platforms) {
    const sourceDir = path.join(RELEASE_DIR, platform);
    const assetName = `html-luau-${version}-${platform}.zip`;
    const zipPath = path.join(ARTIFACTS_DIR, assetName);
    if (fs.existsSync(zipPath)) {
      fs.rmSync(zipPath, { force: true });
    }
    console.log(`Zipping ${platform} -> ${assetName}`);
    zipDirectory(sourceDir, zipPath);
  }

  console.log(`Artifacts written to ${ARTIFACTS_DIR}`);
}

main();
